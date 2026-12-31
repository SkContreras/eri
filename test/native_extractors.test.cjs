const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const {execFileSync}=require('node:child_process');
function reader(id,load=()=>{throw Error('unexpected request')}) {
  class Extension {
    getSetting(key) {return key==='youruploadNative'?'false':'';}
    request(path,options) {return load(options.headers['Miru-Url']+path);}
  }
  const code=fs.readFileSync('extensions/'+id+'.js','utf8')
    .replace('export default class extends Extension','class Reader extends Extension');
  return vm.runInNewContext(code+'\nnew Reader()',{Extension});
}
test('all standalone packages compile with no imports and match the shared code',()=>{
  execFileSync(process.execPath,['tools/extensions/build_native.mjs','--check']);
  for(const {package:id} of [...require('../index.json'),{package:'eriopenanimation'}])
    assert.equal(typeof reader(id).watch,'function');
});
test('AnimeYT reads public choices without requesting an unrelated download or Mega',async()=>{
  const episode='https://animeyt.cc/1/anime/demo-capitulo-1/';
  const frame='https://mytsumi.com/container?id=123';
  const play=frame+'&open=1';
  const video='https://archive.org/download/example/video.mp4';
  const calls=[];
  const t=reader('animeyt.cc',u=>{
    calls.push(u);
    if(u===episode)return '<iframe src="about:blank" data-src="'+frame+'">';
    if(u===frame)return '<a id="mytsumi-intro-play" href="'+frame+'&amp;open=1">';
    if(u===play)return '<a href="https://media.example/unrelated.mp4">Download</a>'+
      '<button data-player-url="https://mega.nz/embed/123"><button data-player-url="'+video+'">';
  });
  const r=await t.watch(episode);
  assert.equal(r.url,video);
  assert.equal(r.headers.Referer,play);
  assert.deepEqual(Object.keys(r.serverChoices),['Archive.org','Mega']);
  assert.equal((await t.watch(r.serverChoices.Mega)).type,'browser');
  assert.deepEqual(calls,[episode,frame,play]);
});
test('D23 keeps the selected audio isolated from the Latino alternatives',async()=>{
  const ep='https://wvw.animed23.com/ver/demo';
  const frame='https://animed23.online/container.php?id=D23-123';
  const t=reader('animed23.com',url=>{
    if(url===frame)return '<a id="embed-intro-play" href="'+frame+'&amp;open=1">';
    if(url.endsWith('open=1'))return ['SUB','LAT'].map(k=>'<a href="'+url+'&amp;lang='+k+'">'+k+'</a>').join('');
    if(url.includes('lang='))return '<button data-player-url="https://archive.org/download/example/'+url.slice(-3)+'.mp4">';
  });
  t._page=async()=>({url:ep,eriFrame:frame});
  t._remember=()=>({media:[]});
  const r=await t.watch(ep);
  assert.match(r.url,/SUB.mp4$/);
  assert.deepEqual(Object.keys(JSON.parse(r.headers['X-Servers'])),['SUB · Archive.org']);
  assert.match((await t.watch(r.serverChoices['LAT · Archive.org'])).url,/LAT.mp4$/);
});
test('Katanime never treats Streamtape HTML named .mp4 as video',async()=>{
  const p='https://streamtape.com/e/demo/name.mp4';
  const t=reader('katanime.net');
  assert.equal((await t.watch(p)).type,'browser');
});
test('Fenix ignores fake file fields and retains the web option',async()=>{
  const t=reader('animefenix.vip',()=>'<script>const fake={file:"){window.fake"}</script>');
  assert.equal((await t.watch('https://bysesukior.com/e/example')).type,'browser');
});
test('OK.ru requires an actual playlist and accepts object or serialized metadata',async()=>{
  for(const string of [true,false]) for(const ok of [false,true]){
    const playlist='https://cdn.example/master.m3u8';
    const data={ondemandHls:playlist};
    const options=JSON.stringify({flashvars:{metadata:string?JSON.stringify(data):data}});
    const t=reader('animeyt.cc',url=>url===playlist?(ok?'#EXTM3U\n#EXT-X-VERSION:3':'<html>Error</html>'):
      '<div data-options="'+options.replaceAll('"','&quot;')+'"></div>');
    assert.equal((await t.watch('https://ok.ru/videoembed/123')).type,ok?'hls':'browser');
  }
});
test('AnimeX only offers the FlixCloud player matching the requested episode',async()=>{
  const ep='https://animex.one/watch/sample-episode-2';
  const calls=[];
  const t=reader('animex.one',u=>{
    calls.push(u);
    if(u===ep)return [1,2].map(n=>'episode:'+n+',player_url:"https://flixcloud.cc/e/'+n+'"').join(',');
    return '<source src="https://cdn.example/movie.mp4">';
  });
  assert.equal((await t.watch(ep)).type,'mp4');
  assert.deepEqual(calls,[ep,'https://flixcloud.cc/e/2']);
});
test('TeraBox share links never masquerade as MP4 when metadata fails',async()=>{
  const t=reader('jiruhublatino',()=>{throw Error('offline')});
  assert.equal((await t.watch('https://1024terabox.com/s/abc')).type,'browser');
  assert.equal((await t.watch('https://cdn.example/a.m3u8')).type,'hls');
});
test('AnimeFLV keeps direct MP4 and web mirrors while rejecting unsupported addresses',async()=>{
  const ep='https://animeflv.at/ver/demo';
  const rows=[['Mega','https://mega.nz/embed/1'],['MP4Upload','https://www.mp4upload.com/embed-sample.html'],
    ['Invalid','https://127.0.0.1/media'],['Port','https://example.test:8161/file.mp4']];
  const t=reader('animeflv.at',u=>u===ep?
    '<title>Demo</title><script>var videos = '+JSON.stringify(rows.map(([title,code])=>({title,code})))+';</script>':
    '<video src="https://a.mp4upload.com:183/example.mp4">');
  const result=await t.watch(ep);
  assert.equal(result.downloadAllowed,false);
  assert.deepEqual(Object.keys(result.serverChoices),['MP4Upload','Mega']);
});
test('MEGA file and legacy embeds converge, incomplete links stay web-only',()=>{
  const {eriPlayerLink,webOnly}=require('node:vm').runInNewContext(
    require('node:fs').readFileSync('tools/extensions/native/urls.js','utf8')+'\n({eriPlayerLink,webOnly})');
  const key='a'.repeat(43);
  for(const path of ['embed/!abcdefgh!', '#!abcdefgh!', 'file/abcdefgh#','embed/abcdefgh#']){
    const link=eriPlayerLink('https://mega.co.nz/'+path+key);
    assert.equal(link,'https://mega.nz/embed/abcdefgh#'+key);
    assert.equal(webOnly(link),true);
  }
  for(const u of ['https://mega.nz/embed/demo','https://mega.nz.evil.org/file/abcdefgh#'+key,'https://mega.nz/folder/abcdefgh#'+key]) assert.equal(eriPlayerLink(u),u);
});
