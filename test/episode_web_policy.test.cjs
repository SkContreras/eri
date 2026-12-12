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
    videoWidth: 1280, videoHeight: 720, starts: 0,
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
  const run = page(idle, media());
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
