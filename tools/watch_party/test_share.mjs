import assert from 'node:assert/strict';
import test from 'node:test';
import { GET } from './invite/api/share.js';
const open=path=>GET(new Request('https://eri-watch-party.vercel.app'+path));
test('web hand-off supports titles, episodes and posts with no automatic launch',async()=>{
  for(const [path,url] of [
    ['/post/2','sameeri://post/2'],
    ['/anime/7?q=A%20B','sameeri://anime/7?q=A%20B'],
    ['/anime/7/3?q=%E6%98%A5','sameeri://anime/7/3?q=%E6%98%A5'],
    ['/api/share?route=anime/7/3&q=X','sameeri://anime/7/3?q=X'],
  ]){
    const r=open(path);
    assert.equal(r.status,200);
    const page=await r.text();
    assert.ok(page.includes('href="'+url+'"'));
    assert.doesNotMatch(page,/<script|supabase|http-equiv/i);
  }
  assert.doesNotMatch(await open('/anime/7?q=%3Cscript%3E').text(),/<script/i);
  for(const path of ['/post/0','/post/2147483648','/post/3?q=x','/anime/2/0?q=x',
    '/anime/2?q=a&q=b','/anime/2?q=x&cmd=go','/anime/2?q=file%3A%2F%2Ftmp']){
    assert.equal(open(path).status,404);
  }
});
