import test from 'node:test';
import assert from 'node:assert/strict';
import {POST} from '../tools/watch_party/invite/api/tmdb.js';

test('optional TMDB proxy rejects arbitrary URLs, parameters, credentials and redirects',async t=>{
  const original = process.env;
  process.env = {...original, TMDB_READ_TOKEN:'fake.test.only', ERI_TMDB_ENABLED:'0'};
  t.after(()=>{process.env=original;});
  const call=(path,query={},headers={})=>POST(new Request('https://eri.example/api/tmdb',{
    method:'POST',headers:{'content-type':'application/json',...headers},body:JSON.stringify({path,query}),
  }));
  let code = 200;
  const mock=t.mock.method(globalThis,'fetch',async()=>Response.json(
      code===200 ? {images:{}} : {error:'private error'}, {status:code}));
  assert.equal((await call('configuration')).status,503);
  process.env.ERI_TMDB_ENABLED='1';
  for(const args of [
    ['https://example.com'],['../account'],['movie/7/../8'],['search/tv?api_key=bad'],
    ['movie/123',{api_key:'secret'}],['tv/2',{append_to_response:'external_ids'}],
    ['configuration',{}, {origin:'https://evil.example'}],
    ['search/movie',{query:'x',include_adult:true}],['person/4',{page:'1'}],
    ['tv/3/season/4',{language:['es']}],['search/multi',{query:'hello'.repeat(100)}],
  ]) assert.equal((await call(...args)).status,400);
  assert.equal(mock.mock.callCount(),0);
  for(const args of [['configuration'],['movie/2',{append_to_response:'credits,images,alternative_titles'}],
    ['tv/12/season/1/translations'],['tv/1/images',{include_image_language:'es,en,ja,null'}],
    ['tv/1/recommendations',{language:'es-MX'}],['person/4',{append_to_response:'combined_credits'}],
    ['discover/movie',{with_companies:4,with_genres:16}],['search/tv',{query:'A & B',first_air_date_year:2025}]]){
    const response=await call(...args);
    assert.equal(response.status,200);
    assert.match(response.headers.get('cache-control'),/no-store/);
    assert.deepEqual(await response.json(),{images:{}});
    const [target,opts]=mock.mock.calls.at(-1).arguments;
    assert.equal(target.origin,'https://api.themoviedb.org');
    assert.equal(target.pathname,'/3/'+args[0]);
    assert.equal(opts.headers.Authorization,'Bearer fake.test.only');
    assert.equal(opts.redirect,'error');
    assert.equal(target.searchParams.has('api_key'),false);
  }
  code=429;
  const response=await call('configuration');
  assert.equal(response.status,429);
  assert.doesNotMatch(await response.text(),/private error/);
});
