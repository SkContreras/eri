// Run: node --test tools/youtube_preview_probe/bridge.test.cjs
const {test} = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const html = fs.readFileSync(path.resolve(__dirname, '../../assets/html/youtube_preview.html'), 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];

function harness({lateChannel = false, autoAck = true} = {}) {
  const messages = [], players = [], timers = new Map(), listeners = {};
  let next = 0;
  const attributes = new Set();
  const viewport = {
    clientWidth: 480, clientHeight: 270, replaceChildren() {},
    setAttribute: name => attributes.add(name),
    removeAttribute: name => attributes.delete(name),
    hasAttribute: name => attributes.has(name),
  };
  const document = {hidden: false, getElementById: () => viewport,
    createElement: () => ({remove() {}}), head: {appendChild() {}},
    addEventListener: (name, fn) => {listeners[name] = fn;},
    removeEventListener() {}};
  function Player(_, opts) {
    this.events = opts.events; this.calls = []; this.opts = opts;
    this.volume = 25; this.muted = true;
    this.setVolume = value => { this.volume = value; this.calls.push('volume:' + value); };
    this.getVolume = () => this.volume;
    this.isMuted = () => this.muted;
    for (const name of ['mute','unMute','playVideo','pauseVideo','destroy']) {
      this[name] = () => {
        this.calls.push(name);
        if (name === 'mute') this.muted = true;
        if (name === 'unMute') this.muted = false;
      };
    }
    players.push(this);
  }
  let now = 0;
  const ctx = {document, URL, performance: {now: () => now}, YT: {Player}, SameeriPreview: {
    postMessage: m => messages.push(JSON.parse(m))},
    setTimeout: (fn, delay) => {timers.set(++next, {fn, delay}); return next;},
    clearTimeout: id => timers.delete(id),
    addEventListener: (name, fn) => {listeners[name] = fn;}, removeEventListener() {}};
  ctx.window = ctx;
  const channel = ctx.SameeriPreview;
  if (lateChannel) delete ctx.SameeriPreview;
  vm.runInNewContext(script, ctx);
  if (autoAck) ctx.SameeriPreviewBridge.acknowledge('__SAMEERI_DOCUMENT_NONCE__');
  const send = (type, generation = 1, data = {}) =>
    ctx.SameeriPreviewBridge.command({type, generation, ...data});
  const load = (generation = 1, data = {}) => send('load', generation,
    {videoId: 'abcdefghijk', origin: 'https://example.org', limitMs: 20000, ...data});
  const ready = player => player.events.onReady({target: player});
  const show = (generation = 1) => send('visibility', generation, {visible: true});
  const tick = delay => {
    const entry = [...timers].find(([, v]) => v.delay === delay);
    assert.ok(entry); timers.delete(entry[0]); entry[1].fn();
  };
  const advance = ms => { now += ms; };
  return {ctx, channel, messages, players, timers, listeners, viewport, send, load, ready, show, tick, advance};
}

test('bridge waits for visibility, readiness and play, and starts audible by default', () => {
  const h = harness();
  assert.equal(h.messages[0].type, 'bridgeReady');
  assert.equal(h.load(), true);
  h.send('play');
  assert.equal(h.players.length, 0);
  h.show();
  const p = h.players[0];
  assert.equal(p.opts.playerVars.controls, 1);
  assert.equal(p.opts.playerVars.autoplay, 0);
  assert.deepEqual(p.calls, []);
  h.ready(p);
  assert.deepEqual(p.calls, ['volume:100','unMute','playVideo']);
  h.show();
  assert.equal(p.calls.filter(c => c === 'playVideo').length, 1);
  p.events.onStateChange({data: 1});
  assert.equal(h.messages.at(-1).state, 1);
  h.tick(20000);
  assert.equal(h.messages.at(-1).reason, 'durationLimit');
  assert.equal(p.calls.at(-1), 'destroy');
});

test('ready alone never autoplays; pause and resume are explicit', () => {
  const h = harness(); h.load(); h.show();
  const p = h.players[0]; h.ready(p);
  assert.deepEqual(p.calls, ['volume:100','unMute']);
  h.send('play'); p.events.onStateChange({data: 1});
  h.send('pause'); h.send('mute', 1, {muted:false}); h.send('play');
  assert.deepEqual(p.calls, ['volume:100','unMute','playVideo','pauseVideo','unMute','playVideo']);
});

test('the viewport reveals only a started trailer and clears it before the next load', () => {
  const h = harness();
  const revealed = () => h.viewport.hasAttribute('data-started');
  h.load(); h.show(); h.send('play');
  const first = h.players[0]; h.ready(first);
  first.events.onStateChange({data: 3});
  assert.equal(revealed(), false);
  first.events.onStateChange({data: 1});
  assert.equal(revealed(), true);
  first.events.onStateChange({data: 3});
  first.events.onStateChange({data: 2});
  assert.equal(revealed(), true);
  h.load(2); h.show(2); h.send('play', 2);
  assert.equal(revealed(), false);
  first.events.onStateChange({data: 1});
  assert.equal(revealed(), false);
  const second = h.players[1]; h.ready(second);
  second.events.onStateChange({data: 1});
  assert.equal(revealed(), true);
  h.send('stop', 2);
  assert.equal(revealed(), false);
});

test('readiness replaces the load deadline with one startup deadline', () => {
  const h = harness(); h.load(); h.show(); h.send('play');
  const p = h.players[0];
  assert.ok([...h.timers.values()].some(timer => timer.delay === 12000));
  h.ready(p);
  assert.equal([...h.timers.values()].some(timer => timer.delay === 12000), false);
  const startup = [...h.timers].find(([, timer]) => timer.delay === 10000)?.[0];
  assert.ok(startup);
  h.ready(p);
  assert.equal(h.timers.has(startup), true);
  h.tick(10000);
  assert.equal(h.messages.at(-1).code, 'loadTimeout');
  assert.equal(p.calls.at(-1), 'destroy');
});

test('audio preferences survive new trailers; manual changes are reported while paused and on teardown', () => {
  const h = harness();
  h.load(); h.show(); h.send('play');
  const first = h.players[0];
  h.ready(first);
  assert.equal(first.volume, 100);
  assert.equal(first.muted, false);
  first.events.onStateChange({data:1});
  first.setVolume(42);
  h.tick(200);
  assert.deepEqual(h.messages.at(-1).audio, {volume:42, muted:false});
  h.send('pause');
  first.mute();
  h.tick(200);
  assert.deepEqual(h.messages.at(-1).audio, {volume:42, muted:true});
  h.send('play');
  assert.equal(first.volume, 42);
  assert.equal(first.muted, true);
  first.setVolume(33);
  h.send('reset');
  const lastAudio = h.messages.filter(m => m.type === 'audioChanged').at(-1).audio;
  assert.deepEqual(lastAudio, {volume:33,muted:true});
  assert.equal(h.timers.size, 0);
  h.load(2, {videoId:'abcdefghij2',audio:lastAudio}); h.show(2); h.send('play',2);
  const second = h.players[1];
  h.ready(second);
  assert.deepEqual(second.calls, ['volume:33','mute','playVideo']);
  const before = h.messages.length;
  h.ready(first); first.events.onStateChange({data:1});
  assert.equal(h.messages.length,before);
});

test('audible autoplay retries muted without changing saved audio', () => {
  const h = harness();
  h.load(1); h.show(); h.send('play');
  const p = h.players[0];
  p.events.onReady({target:p});
  p.events.onAutoplayBlocked();
  assert.equal(h.messages.some(m => m.type === 'autoplayBlocked'),false);
  assert.deepEqual(p.calls, ['volume:100','unMute','playVideo','mute','playVideo']);
  p.events.onStateChange({data:1}); h.tick(200);
  assert.equal(h.messages.some(m => m.type === 'audioChanged'),false);
  assert.equal(p.muted, true);
  p.unMute(); h.tick(200);
  assert.equal(h.messages.some(m => m.type === 'audioChanged'),false);
  h.send('stop');
  assert.equal(h.timers.size,0);
});

test('a player still blocked after the muted retry keeps native controls', () => {
  const h = harness();
  h.load(1); h.show(); h.send('play');
  const p = h.players[0];
  p.events.onReady({target:p});
  p.events.onAutoplayBlocked();
  p.events.onAutoplayBlocked();
  assert.equal(h.messages.at(-1).type, 'autoplayBlocked');
  assert.equal(h.viewport.hasAttribute('data-started'),true);
  assert.equal(p.calls.filter(call => call === 'playVideo').length,2);
});

test('full trailer omits the duration cutoff and releases on natural end', () => {
  const h = harness();
  h.load(1, {fullPreview: true}); h.show(); h.send('play');
  const p = h.players[0]; h.ready(p);
  p.events.onStateChange({data:1});
  assert.equal([...h.timers.values()].some(v => v.delay === 20000), false);
  assert.equal(p.volume, 100);
  assert.equal(p.muted, false);
  p.events.onStateChange({data:0});
  assert.equal(h.messages.at(-1).type, 'ended');
  assert.equal(p.calls.at(-1), 'destroy');
});

test('invalid audio configuration is rejected', () => {
  const h = harness();
  for (const [i,audio] of [{volume:101,muted:false},{volume:-1,muted:true},
    {volume:3.5,muted:false},{volume:30,muted:'false'},{volume:20,muted:false,extra:true}].entries()) {
    assert.equal(h.load(i+1,{audio}),false);
  }
  assert.equal(h.players.length,0);
});

test('invalid id, origin and limits are rejected; stale events cannot cross generations', () => {
  const h = harness();
  assert.equal(h.load(1, {videoId:'bad'}), false);
  assert.equal(h.load(2, {origin:'file:///tmp'}), false);
  assert.equal(h.load(3, {limitMs:31000}), false);
  h.load(4); h.show(4);
  const old = h.players[0];
  h.load(5); h.show(5);
  const count = h.messages.length;
  h.ready(old); old.events.onStateChange({data:1}); old.events.onError({data:153});
  assert.equal(h.messages.length, count);
  assert.equal(h.send('play', 4), false);
  assert.equal(h.load(4), false);
  assert.equal(old.calls.at(-1), 'destroy');
});

test('scroll preserves one iframe, pauses pending playback and freezes the remaining budget', () => {
  const h = harness(); h.load(); h.show(); h.send('play');
  const p = h.players[0]; h.ready(p); p.events.onStateChange({data: 1});
  h.advance(7000);
  h.send('visibility', 1, {visible: false});
  assert.equal(p.calls.at(-1), 'pauseVideo');
  assert.equal(h.timers.size, 0);
  h.advance(90000);
  // A late play event cannot start background audio or destroy the session.
  p.events.onStateChange({data: 1});
  assert.equal(p.calls.at(-1), 'pauseVideo');
  assert.equal(h.timers.size, 0);
  h.send('play');
  h.show();
  assert.equal(p.calls.filter(call => call === 'playVideo').length, 1);
  h.send('play');
  p.events.onStateChange({data: 1});
  assert.equal(h.players.length, 1);
  assert.equal(p.calls.at(-1), 'playVideo');
  h.tick(13000);
  assert.equal(h.messages.at(-1).reason, 'durationLimit');
});

test('a manual pause is preserved across scroll and document loss still stops playback', () => {
  const h = harness(); h.load(1, {fullPreview: true}); h.show(); h.send('play');
  const p = h.players[0]; h.ready(p); p.events.onStateChange({data: 1});
  p.events.onStateChange({data: 2});
  h.send('visibility', 1, {visible: false});
  h.show(); h.listeners.resize();
  assert.equal(p.calls.filter(call => call === 'playVideo').length, 1);
  assert.ok(!p.calls.includes('destroy'));
  h.ctx.document.hidden = true;
  h.listeners.visibilitychange();
  assert.equal(p.calls.at(-1), 'destroy');
});

test('hidden or undersized surface never starts and visibility loss cancels an unfinished load', () => {
  const h = harness(); h.viewport.clientHeight = 199;
  h.load(); h.show(); h.send('play');
  assert.equal(h.players.length, 0);
  h.viewport.clientHeight = 270; h.listeners.resize();
  const p = h.players[0]; h.ready(p);
  h.send('visibility', 1, {visible:false});
  assert.equal(h.messages.at(-1).reason, 'hidden');
  assert.equal(p.calls.at(-1), 'destroy');
  assert.equal(h.timers.size, 0);
});

test('timeout, error 153 and pagehide destroy the session', () => {
  for (const kind of ['timeout','error','pagehide']) {
    const h = harness(); h.load(); h.show();
    const p = h.players[0];
    if (kind === 'timeout') h.tick(12000);
    if (kind === 'error') p.events.onError({data:153});
    if (kind === 'pagehide') h.listeners.pagehide();
    assert.equal(p.calls.at(-1), 'destroy');
    assert.equal(h.timers.size, 0);
    assert.equal(h.messages.at(-1).type, ({timeout:'error',error:'error',pagehide:'stopped'})[kind]);
    if (kind === 'error') assert.equal(h.messages.at(-1).code, 153);
  }
});

test('official pause does not restart on resize; disposal after stop is final', () => {
  const h = harness(); h.load(); h.show(); h.send('play');
  const p = h.players[0]; h.ready(p); p.events.onStateChange({data:1});
  p.events.onStateChange({data:2}); h.listeners.resize();
  assert.equal(p.calls.filter(c => c === 'playVideo').length, 1);
  h.send('play');
  assert.equal(p.calls.filter(c => c === 'playVideo').length, 2);
  h.send('stop');
  assert.equal(h.send('dispose'), true);
  assert.equal(h.load(2), false);
});

test('reset acknowledges destruction and same document accepts next video', () => {
  const h = harness(); h.load(); h.show(); h.send('play');
  const first = h.players[0]; h.ready(first);
  assert.equal(h.send('reset'), true);
  assert.equal(first.calls.at(-1), 'destroy');
  assert.equal(h.messages.at(-1).type, 'resetDone');
  assert.equal(h.messages.at(-1).generation, 1);
  assert.equal(h.timers.size, 0);
  assert.equal(h.load(2, {videoId:'abcdefghij2'}), true);
  h.show(2); h.send('play', 2);
  assert.equal(h.players.length, 2);
  const count = h.messages.length;
  first.events.onStateChange({data:1});
  assert.equal(h.messages.length, count);
  assert.equal(h.send('reset', 1), false);
  assert.equal(h.players[1].opts.videoId, 'abcdefghij2');
});

test('thirty carousel selections release each iframe and ignore late events', () => {
  const h = harness();
  for (let generation = 1; generation <= 30; generation++) {
    assert.equal(h.load(generation), true);
    h.show(generation);
    h.send('play', generation);
    const player = h.players.at(-1);
    h.ready(player);
    player.events.onStateChange({data: 1});
    assert.equal(h.messages.at(-1).generation, generation);
    assert.equal(h.send('reset', generation), true);
    assert.equal(h.messages.at(-1).type, 'resetDone');
    assert.equal(player.calls.filter(call => call === 'destroy').length, 1);
    const count = h.messages.length;
    player.events.onError({data: 153});
    assert.equal(h.messages.length, count);
    assert.equal(h.timers.size, 0);
  }
  assert.equal(h.players.length, 30);
});


test('offline handshake retries a late channel and requires matching acknowledgement', () => {
  const h = harness({lateChannel: true, autoAck: false});
  assert.equal(h.messages.length, 0);
  assert.equal(h.load(), false);
  h.ctx.SameeriPreview = h.channel;
  h.tick(200);
  assert.equal(h.messages[0].type, 'bridgeReady');
  assert.equal(h.ctx.SameeriPreviewBridge.acknowledge('wrong'), false);
  h.tick(200);
  assert.equal(h.messages.length, 2);
  assert.equal(h.ctx.SameeriPreviewBridge.acknowledge('__SAMEERI_DOCUMENT_NONCE__'), true);
  assert.equal(h.timers.size, 0);
  assert.equal(h.players.length, 0);
  assert.equal(h.load(), true);
});

test('offline handshake retries are bounded', () => {
  const h = harness({lateChannel: true, autoAck: false});
  for (let i = 0; i < 20; i++) h.tick(200);
  assert.equal(h.timers.size, 0);
  assert.equal(h.players.length, 0);
});

test('full trailers report progress once per second, with no duplicate or paused positions', () => {
  const h = harness();
  h.load(1, {fullPreview: true}); h.show(); h.send('play');
  const p = h.players[0]; h.ready(p);
  p.getDuration = () => 180;
  p.getCurrentTime = () => 1.25;
  p.events.onStateChange({data:1});
  const samples = () => h.messages.filter(m => m.type === 'timeline');
  for (let i=0; i<4; i++) h.tick(200);
  assert.equal(samples().length, 0);
  h.tick(200);
  assert.equal(samples()[0].time.position, 1250);
  for (let i=0; i<5; i++) h.tick(200);
  assert.equal(samples().length, 1);
  p.events.onStateChange({data:2});
  p.getCurrentTime = () => 43;
  for (let i=0; i<10; i++) h.tick(200);
  assert.equal(samples().length, 1);
  p.events.onStateChange({data:1});
  for (let i=0; i<5; i++) h.tick(200);
  assert.equal(samples()[1].time.position, 43000);
  h.send('dispose');
  assert.equal(h.timers.size, 0);
});
