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

test('Vercel rewrites keep the public path authoritative', async () => {
  for (const [path, destination] of [
    ['/post/123?route=post/123&id=123', 'sameeri://post/123'],
    ['/anime/1?q=A&route=anime/1&id=1', 'sameeri://anime/1?q=A'],
    ['/anime/1/2?q=A&route=anime/1/2&id=1&episode=2', 'sameeri://anime/1/2?q=A'],
    ['/post/123?route=post%2F123', 'sameeri://post/123'],
    ['/anime/1?q=A&route=anime/1', 'sameeri://anime/1?q=A'],
    ['/anime/1/2?route=anime/1/2&q=A', 'sameeri://anime/1/2?q=A'],
  ]) {
    const response = open(path);
    assert.equal(response.status, 200);
    assert.ok((await response.text()).includes('href="' + destination + '"'));
  }
  for (const path of [
    '/post/123?route=post/123&id=124',
    '/post/123?route=post/123&id=123&id=123',
    '/post/123?route=post/123&episode=1',
    '/anime/1/2?q=A&route=anime/1/2&id=1&episode=3',
    '/anime/1/2?q=A&episode=2',
    '/post/123?route=post/124',
    '/post/123?route=post/123&route=post/123',
    '/anime/1/2?q=A&route=anime/1',
    '/api/share?route=post/1&route=post/2',
    '/post/123?route=post/123&cmd=test',
  ]) assert.equal(open(path).status, 404);
});
