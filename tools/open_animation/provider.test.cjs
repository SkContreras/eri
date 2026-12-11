const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');

const source=fs.readFileSync(path.join(__dirname,'../../extensions/eriopenanimation.js'),'utf8');
const names=[
  'Caminandes-_Llama_Drama_-_Short_Movie.ogv',
  'Caminandes,_Gran_Dillama_-_Blender_Foundation.webm',
  'Caminandes_3_-_Llamigos_-_Blender_Animated_Short.webm'
];
function provider(request) {
  const context=vm.createContext({Extension:class {async request(...args){return request(...args);}}});
  vm.runInContext(source.replace(/export default class[^\n]*/,'globalThis.Provider = class extends Extension {'),context);
  return new context.Provider();
}
function derivative(file,height,host='upload.wikimedia.org') {
  return {src:'https://'+host+'/wikipedia/commons/transcoded/a/ab/'+encodeURIComponent(file)+'/'+height+'p.mp4',height};
}
function fixture(file,derivatives) {
  return {query:{pages:[{title:'File:'+file.replaceAll('_',' '),videoinfo:[{derivatives}]}]}};
}

test('offline catalog and stable ids for all three explicitly licensed episodes',async()=>{
  const ext=provider(()=>{throw Error('catalog must not require network');});
  await ext.load();
  const cards=await ext.latest(1);
  assert.equal(cards.length,1);
  assert.equal((await ext.latest(2)).length,0);
  assert.equal((await ext.search('caminandes',1)).length,1);
  const detail=await ext.detail(cards[0].url);
  assert.equal(detail.episodes[0].urls.length,3);
  for (const ep of detail.episodes[0].urls) assert.equal(ep.downloadLocatorStable,true);
  assert.match(detail.desc,/CC BY-SA 3.0/);
  assert.equal(await ext.downloadEpisode('not-reviewed'),null);
});

test('select only MP4 versions of exact reviewed file, highest first',async()=>{
  const ext=provider((url,options)=>{
    const query=new URL('https://commons.wikimedia.org'+url).searchParams;
    const file=query.get('titles').slice(5);
    assert.equal(query.get('prop'),'videoinfo');
    assert.equal(options.timeoutMs,10000);
    return fixture(file,[derivative(file,360),derivative(file,1080),
      derivative(file,2160,'evil.example'),derivative('unrelated.webm',4320),
      {src:'https://upload.wikimedia.org/wikipedia/commons/transcoded/a/ab/'+file+'/720p.webm',height:720}]);
  });
  for (let i=0;i<names.length;i++) {
    const result=await ext.downloadEpisode('caminandes/'+(i+1));
    assert.equal(result.downloadAllowed,true);
    assert.equal(result.type,'mp4');
    assert.match(result.url,/1080p\.mp4$/);
    assert.match(result.downloadAlternatives[0].url,/360p\.mp4$/);
    assert.equal(result.downloadAlternatives[0].downloadAllowed,true);
    assert.equal((await ext.watch('caminandes/'+(i+1))).url,result.url);
  }
});

test('only the confirmed alternate archive is used after API failure',async()=>{
  const ext=provider(()=>{throw Error('offline');});
  await assert.rejects(ext.downloadEpisode('caminandes/1'));
  await assert.rejects(ext.downloadEpisode('caminandes/2'));
  const result=await ext.downloadEpisode('caminandes/3');
  assert.equal(result.downloadAllowed,true);
  assert.match(result.url,/^https:\/\/archive\.org\/download\/CaminandesLlamigos\//);
});

test('wrong file or no eligible MP4 is not a downloadable episode',async()=>{
  const ext=provider(()=>fixture('Different.webm',[derivative(names[0],360)]));
  await assert.rejects(ext.downloadEpisode('caminandes/1'),/No published MP4/);
});
