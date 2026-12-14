import test from 'node:test';
import assert from 'node:assert/strict';
import {profileInput} from './profiles.ts';

const token='A'.repeat(43), sealed='B'.repeat(48);
test('Only a digest of the access capability reaches the database', async()=>{
  const valid=await profileInput({action:'create',token,revision:0,sealed});
  assert.match(valid.p_handle,/^[a-f0-9]{64}$/);
  assert.equal(JSON.stringify(valid).includes(token),false);
  const read=await profileInput({token,action:'read',revision:1});
  assert.equal(valid.p_handle,read.p_handle);
  assert.equal(read.p_sealed,null);
});
test('Bounded envelopes, explicit actions and positive revisions for changes',async()=>{
  const write={action:'write',revision:1,sealed,token};
  assert.ok(await profileInput(write));
  for(const change of [
    {token:'short'}, {action:'other'}, {action:'create'}, {action:'read'},
    {action:'erase'}, {revision:0}, {revision:-1}, {revision:1.2},
    {sealed:'not base64'}, {sealed:'A'.repeat(2097156)},
  ]){
    assert.equal(await profileInput({...write,...change}),null);
  }
  assert.ok(await profileInput({action:'erase',revision:1,token}));
});
