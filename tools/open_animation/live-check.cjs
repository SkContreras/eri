// Optional live-network smoke check. Fetch only metadata and a short prefix
// of each publicly published MP4, never download an entire movie in CI.
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const assert=require('node:assert/strict');
const ua='Sameeri/1.0 (https://github.com/SkContreras/eri; public media integration check)';
const source=fs.readFileSync(path.join(__dirname,'../../extensions/eriopenanimation.js'),'utf8');

function allowed(url) {
  return url.protocol==='https:' && !url.username && !url.password &&
    ['commons.wikimedia.org','upload.wikimedia.org','thumb.wikimedia.org','archive.org'].includes(url.hostname)
    || (url.protocol==='https:' && !url.username && !url.password && url.hostname.endsWith('.archive.org'));
}
async function request(url,headers={}) {
  let current=new URL(url);
  for(let n=0;n<5;n++){
    assert.ok(allowed(current),'unexpected public media host');
    const r=await fetch(current,{headers:{'User-Agent':ua,...headers},
      redirect:'manual',signal:AbortSignal.timeout(15000)});
    if([301,302,303,307,308].includes(r.status)){
      await r.body?.cancel();
      current=new URL(r.headers.get('location'),current);
      continue;
    }
    return r;
  }
  throw Error('too many redirects');
}
async function prefix(url) {
  const r=await request(url,{Range:'bytes=0-63','Accept-Encoding':'identity'});
  if(r.status!==200&&r.status!==206){await r.body?.cancel();throw Error('HTTP '+r.status);}
  if((r.headers.get('content-type')||'').includes('text/html')){
    await r.body?.cancel();throw Error('unexpected HTML');
  }
  const reader=r.body.getReader();
  let bytes=Buffer.alloc(0);
  try{
    while(bytes.length<12){
      const {value,done}=await reader.read();
      if(done)break;
      bytes=Buffer.concat([bytes,Buffer.from(value).subarray(0,64)]);
    }
  }finally{await reader.cancel();}
  assert.equal(bytes.subarray(4,8).toString('ascii'),'ftyp','expected ISO BMFF video');
}
async function main(){
  const context=vm.createContext({Extension:class{
    async request(url){
      const response=await request('https://commons.wikimedia.org'+url);
      if(!response.ok){await response.body?.cancel();throw Error('metadata HTTP '+response.status);}
      return response.json();
    }
  }});
  vm.runInContext(source.replace(/export default class[^\n]*/,'globalThis.Provider = class extends Extension {'),context);
  const provider=new context.Provider();
  let failures=0;
  for(const id of ['caminandes/1','caminandes/2','caminandes/3']){
    try{
      const media=await provider.downloadEpisode(id);
      let success=false;
      for(const choice of [media,...media.downloadAlternatives]){
        if(!choice.downloadAllowed)continue;
        try{await prefix(choice.url);console.log(id+': public MP4 responded with a valid header');success=true;break;}
        catch(e){console.warn(id+': candidate '+new URL(choice.url).hostname+' failed: '+e.message);}
      }
      if(!success)failures++;
    }catch(e){console.error(id+': '+e.message);failures++;}
  }
  if(failures)process.exitCode=1;
}
main().catch(e=>{console.error(e.message);process.exitCode=1;});
