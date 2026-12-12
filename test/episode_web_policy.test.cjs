const assert = require('node:assert/strict');
const {test} = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const policy = fs.readFileSync(path.join(__dirname, '../desktop/episode_web_policy.h'), 'utf8');
const scripts = Object.fromEntries([...policy.matchAll(/char (k\w+)\[\] = R"JS\((.*?)\)JS";/gs)]
    .map(([, name, source]) => [name, new vm.Script(source)]));

function media(overrides = {}) {
  return {
    paused: false, ended: false, readyState: 3, currentTime: 1.5, duration: 30,
    clientWidth: 800, clientHeight: 450, videoWidth: 1280, videoHeight: 720, starts: 0,
    pause() { this.paused = true; },
    async play() { this.starts++; this.paused = false; },
    ...overrides,
  };
}

function page(...elements) {
  const ctx = vm.createContext({document: {querySelectorAll: () => elements}});
  return name => scripts[name].runInContext(ctx);
}

test('hide and show resume only previously playing media, once', () => {
  const active = media(), manual = media({paused: true}), ended = media({ended: true});
  const empty = media({readyState: 0}), seek = media();
  const run = page(active, manual, ended, empty, seek);
  run('kHide');
  run('kHide');
  assert.equal(active.paused, true);
  seek.currentTime = 12;
  run('kShow');
  run('kShow');
  assert.equal(active.paused, false);
  assert.equal(active.starts, 1);
  for (const v of [manual, ended, empty, seek]) assert.equal(v.starts, 0);
});

test('sample returns numeric media properties and ignores a paused preview', () => {
  const idle = media({paused: true, videoWidth: 1920, videoHeight: 1080});
  const run = page(idle, media({clientWidth: 0, videoWidth: 640}), media());
  assert.deepEqual([...run('kSample')], [1280, 720, 1500, 30000, 1, 0]);
  assert.deepEqual([...page()('kSample')], []);
});

test('MyTsumi filters downloads, disabled and hidden tabs and only activates an offered server', () => {
  const clicked = [], reports = [];
  function button(textContent, ...classes) {
    return {textContent, clientWidth: 80, clientHeight: 30,
      classList: {contains: name => classes.includes(name)},
      click: () => clicked.push(textContent)};
  }
  const tabs = [
    button('1 Byse', 'is-active'), button('2 Omega'), button('3 MEGA', 'mytsumi-download-tab'),
    {...button('4 OK'), disabled:true}, {...button('5 Epsilon'), clientWidth:0},
    button('6 Abyss'), button('Ad'), button('Download'),
  ];
  const parent = {postMessage: (data, site) => reports.push({data, site})};
  let receive;
  const ctx = vm.createContext({
    location: {origin:'https://mytsumi.com', hostname:'mytsumi.com'}, top:parent, parent,
    window: {addEventListener(name, cb) { if (name === 'message') receive = cb; }},
    document: {querySelectorAll: () => tabs, querySelector: () => null,
      body:{innerText:'No se pudo cargar esta fuente.'}, addEventListener() {}},
  });
  scripts.kFrameSetup.runInContext(ctx)(() => [], () => {}, () => {});
  const send = (action, origin='https://animeyt.cc') => receive(
      {source:parent, origin, data:{topic:'sameeri.episode.v1', action}});
  send('sample');
  assert.equal(reports[0].site, 'https://animeyt.cc');
  assert.deepEqual([...reports[0].data.value], [7,3,1,35]);
  for (const cmd of [1,3,4,5,7,'2']) send(cmd);
  send(2, 'https://outside.example');
  assert.deepEqual(clicked, []);
  send(2);
  assert.deepEqual(clicked, ['2 Omega']);
});

test('only a visible direct player can provide observations, which expire on a switch', () => {
  const sent = [];
  const player = {postMessage: message => sent.push(message.action)};
  const iframe = {clientWidth:320, clientHeight:200, src:'https://mytsumi.com/player', contentWindow:player};
  let receive;
  const top = {addEventListener(name, cb) { if (name === 'message') receive = cb; }};
  const document = {querySelectorAll: () => [iframe]};
  const ctx = vm.createContext({window:top, top, document, URL,
    location:{origin:'https://animeyt.cc',hostname:'animeyt.cc'}});
  scripts.kFrameSetup.runInContext(ctx)(() => [], () => {}, () => {});
  const report = (source, origin, value) => receive({source, origin, data:{topic:'sameeri.episode.v1', value}});
  const run = action => [...document[Symbol.for('sameeri.episode.frame')](action)];
  const good = [7,4,2,3,1920,1080,950,4500,1,0];
  report({}, 'https://mytsumi.com', good);
  report(player, 'https://other.example', good);
  report(player, 'https://mytsumi.com', [7,3,'2',3]);
  assert.deepEqual(run('sample'), [7,0,0,0]);
  report(player, 'https://mytsumi.com', good);
  assert.deepEqual(run('sample'), good);
  assert.deepEqual(run(1), [7,0,0,0]);
  assert.deepEqual(sent, ['sample','sample',1]);
});

test('nested video reports are tied to the selected provider, exact window and origin', () => {
  const posts = [], relayed = [];
  const top = {postMessage: (data, origin) => posts.push([Array.from(data.value), origin])};
  const leaf = {postMessage: (data, origin) => relayed.push([data.action, origin])};
  const provider = 'https://mega.nz';
  const active = {textContent:'3MEGA', clientWidth:48, clientHeight:32,
    classList:{contains: name => name === 'is-active'}};
  const iframe = {src:provider + '/embed', clientWidth:640, clientHeight:360, contentWindow:leaf};
  let receive;
  let pending;
  const ctx = vm.createContext({URL, setTimeout(cb) { pending = cb; return 1; },
    clearTimeout() { pending = undefined; },
    location:{hostname:'mytsumi.com', origin:'https://mytsumi.com'},
    window:{addEventListener(_, cb) { receive = cb; }}, parent:top, top,
    document:{querySelectorAll: s => s === 'iframe' ? [iframe] : [active],
      querySelector:() => null, addEventListener() {}, body:{innerText:''}}});
  scripts.kFrameSetup.runInContext(ctx)(() => [], () => {}, () => {});
  const topic = 'sameeri.episode.v1';
  for (const action of ['sample','hide','show'])
    receive({source:top, origin:'https://animeyt.cc', data:{topic, action}});
  assert.deepEqual(relayed, ['sample','hide','show'].map(a => [a,provider]));
  assert.equal(pending, undefined);
  receive({source:top, origin:'https://animeyt.cc', data:{topic, action:'sample'}});
  assert.equal(posts.length, 0);
  pending();
  assert.deepEqual(posts[0][0], [7,2,3,4]);
  receive({source:top, origin:'https://animeyt.cc', data:{topic, action:'sample'}});
  const valid = [1920,1080,3400,100000,1,0];
  const report = (source,origin,value) => receive({source,origin,data:{topic:topic+'.media',value}});
  report(leaf, 'https://mega.nz.invalid', valid);
  report({}, provider, valid);
  report(leaf, provider, ['url',1,2,3,4,5]);
  assert.equal(posts.length, 1);
  report(leaf, provider, valid);
  assert.equal(pending, undefined);
  assert.deepEqual(posts[1], [[7,4,3,4,...valid],'https://animeyt.cc']);
  active.textContent = '4Abyss';
  report(leaf, provider, valid);
  assert.equal(posts.length, 2);
  iframe.src = 'https://player.abyssplayer.com/example';
  report(leaf, 'https://player.abyssplayer.com', [-1]);
  assert.deepEqual(posts[2][0], [7,3,6,32]);
});

test('the inner player accepts media commands only from MyTsumi, never a server change', () => {
  let receive, paused = 0;
  const top = {}, replies = [];
  const parent = {parent:top, postMessage:(data,origin) => replies.push([data.value, origin])};
  const ctx = vm.createContext({top,parent,location:{hostname:'ok.ru',origin:'https://ok.ru'},
    window:{addEventListener(_,cb) {receive = cb;}}, document:{addEventListener(){}}});
  const install = () => scripts.kFrameSetup.runInContext(ctx)(
      () => [1280,720,100,5000,1,0], () => paused++, () => {});
  install();
  const original = receive;
  install();
  assert.equal(receive, original);
  const send = (source,origin,action) => receive({source,origin,data:{topic:'sameeri.episode.v1.media',action}});
  send(top, 'https://mytsumi.com', 'sample');
  send(parent, 'https://other.example', 'hide');
  send(parent, 'https://mytsumi.com', 2);
  assert.equal(replies.length, 0);
  assert.equal(paused, 0);
  send(parent, 'https://mytsumi.com', 'sample');
  send(parent, 'https://mytsumi.com', 'hide');
  assert.equal(paused, 1);
  assert.deepEqual(replies, [[[1280,720,100,5000,1,0],'https://mytsumi.com']]);
});

test('missing dynamic frame handler uses accessible media only for an exact shared origin', () => {
  let receive, pending;
  const reports = [];
  const parent = {postMessage: data => reports.push(Array.from(data.value))};
  const origin = 'http://127.0.0.1:4567';
  const doc = {location:{origin}};
  const child = {document:doc, postMessage() {}};
  const button = {textContent:'3MEGA',clientWidth:24,clientHeight:24,
    classList:{contains:name => name === 'is-active'}};
  const frame = {clientWidth:600,clientHeight:400,src:origin+'/provider',contentWindow:child};
  const ctx = vm.createContext({URL, location:new URL(origin), top:parent, parent,
    setTimeout(cb) {pending = cb; return 1;}, clearTimeout() {pending = null;},
    window:{addEventListener(_,cb){receive = cb;}},
    document:{querySelectorAll:q=>q==='iframe'?[frame]:[button],
      querySelector:()=>null,addEventListener(){},body:{innerText:''}}});
  const seen = [];
  scripts.kFrameSetup.runInContext(ctx)(d => {
    seen.push(d);
    return [640,360,80,1200,1,0];
  }, () => {}, () => {});
  function poll() {
    receive({origin,source:parent,data:{topic:'sameeri.episode.v1',action:'sample'}});
    pending();
    return reports.at(-1);
  }
  assert.deepEqual(poll(),[7,4,3,4,640,360,80,1200,1,0]);
  assert.deepEqual(seen,[doc]);
  doc.location.origin = 'https://different.example';
  assert.deepEqual(poll(),[7,2,3,4]);
  Object.defineProperty(child,'document',{get(){throw new Error('opaque');}});
  assert.deepEqual(poll(),[7,2,3,4]);
  assert.equal(seen.length,1);
});
