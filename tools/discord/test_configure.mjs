import assert from 'node:assert/strict';
import test from 'node:test';
import { setup } from './configure.mjs';
import { applicationId, command, verificationKey } from '../watch_party/invite/lib/discord.js';
import { origin } from '../watch_party/invite/links.js';

const guild = {oauth2_install_params:{scopes:['bot'],permissions:'0'}};
const original = {id:applicationId, verify_key:verificationKey,
  interactions_endpoint_url:origin+'/api/discord', integration_types_config:{0:guild}};
function service(app=original,commands=[]) {
  let current=structuredClone(app);
  const changes=[];
  async function fetcher(url,options) {
    assert.equal(new URL(url).origin,'https://discord.com');
    assert.equal(options.headers.Authorization,'Bot synthetic');
    assert.equal(options.redirect,'error');
    const body = options.body && JSON.parse(options.body);
    if (options.method!=='GET') changes.push({ method: options.method, path: new URL(url).pathname, body });
    if(url.endsWith('/applications/@me')) {
      if(options.method==='PATCH') current = {...current,...body};
      return Response.json(current);
    }
    if(url.endsWith('/commands')) {
      if(!body) return Response.json(commands);
      const registered = {...body,application_id:applicationId,id:'21'};
      commands=[registered];
      return Response.json(registered);
    }
    if(url.endsWith('/commands/21'))return Response.json(commands[0]);
    throw Error('Unexpected route');
  }
  return {changes,fetcher};
}
test('registers only /eri with user scopes and preserves server defaults', async()=>{
  const {fetcher,changes}=service();
  await setup('synthetic',{fetcher});
  assert.deepEqual(changes.map(x=>x.method),['PATCH','POST']);
  assert.deepEqual(changes[0].body,{integration_types_config:{0:guild,1:{
    oauth2_install_params:{scopes:['applications.commands'],permissions:'0'}}}});
  assert.deepEqual(changes[1].body,command);
  assert.equal(changes[1].path,'/api/v10/applications/'+applicationId+'/commands');
  await setup('synthetic',{fetcher,check:true});
  assert.equal(changes.length,2);
});
test('wrong app, wrong URL, conflicting command or existing personal permissions cause no writes',async()=>{
  for (const [app,commands] of [
    [{...original,id:'1'}], [{...original,verify_key:'bad'}],
    [{...original,interactions_endpoint_url:null}], [original,[{name:'eri',type:1}]],
    [{...original,integration_types_config:{1:{oauth2_install_params:{scopes:['identify']}}}}],
  ]) {
    const {fetcher,changes}=service(app,commands);
    await assert.rejects(setup('synthetic',{fetcher}));
    assert.equal(changes.length,0);
  }
});
