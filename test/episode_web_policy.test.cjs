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
