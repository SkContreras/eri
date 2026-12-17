const assert = require('node:assert/strict');
const {test} = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const policy = ['episode_web_media.h', 'episode_web_policy.h']
    .map(file => fs.readFileSync(path.join(__dirname, '../desktop', file), 'utf8')).join('\n');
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

test('decode errors override stale dimensions and tiny moving previews do not count', () => {
  const tiny = media({clientWidth: 48, clientHeight: 27});
  assert.deepEqual([...page(tiny, media({error:{code:4}}))('kSample')], [-1]);
  assert.deepEqual([...page(tiny)('kSample')], []);
});

function directSite(hostname, options, source) {
  const clicks = [], commands = [];
  let receive, active = 0, opened = true;
  const child = {postMessage: (data, origin) => commands.push([data.action, origin])};
  const frame = {contentWindow:child, src:source, clientWidth:640, clientHeight:360};
  const tabs = options.map((label, i) => {
    const classes = {contains: name => name === 'active' && i === active};
    return {
      classList:classes, parentElement:{classList:classes, title:label},
      getAttribute: () => String(i), textContent:label, clientWidth:70, clientHeight:40,
      matches: () => label === 'VIP', click() {
        clicks.push(label);
        active = i;
        opened = false;
      },
    };
  });
  const start = {clientWidth:50, clientHeight:50, click() { clicks.push('start'); opened = true; }};
  const document = {
    querySelectorAll: () => tabs,
    querySelector: selector => selector.includes('iframe') ? (opened ? frame : null) : (opened ? null : start),
  };
  const top = {addEventListener(_,cb) {receive = cb;}};
  const ctx = vm.createContext({URL, atob, document, top, window:top, location:new URL('https://' + hostname)});
  scripts.kFrameSetup.runInContext(ctx)(() => [], () => {}, () => {});
  const run = action => Array.from(document[Symbol.for('sameeri.episode.frame')](action) || []);
  const report = (origin, value, source = child) =>
    receive({source, origin, data:{topic:'sameeri.episode.v1.media', value}});
  return {clicks, commands, report, run, frame, tabs, close() {opened = false;}};
}

test('Latanime follows only known redirects in the selected player and preserves the start gesture', () => {
  const p = directSite('latanime.org', ['dsvplay','mixdrop','download','unknown'],
      'https://latanime.org/reproductor');
  const sample = [1920,1080,1200,1500000,1,0];
  assert.deepEqual(p.run('sample'), [7,2,9,384]);
  p.report('https://playmogo.com',[-1]);
  assert.deepEqual(p.run('sample'), [7,3,9,384]);
  p.run(8);
  assert.deepEqual(p.clicks, ['mixdrop','start']);
  p.report('https://playmogo.com',[-1]);
  p.report('https://mxdrop.st.other.example',sample);
  p.report('https://mxdrop.st',sample,{});
  p.report('https://mxdrop.st',['foo',1,2,3,4,5]);
  assert.deepEqual(p.run('sample'), [7,2,8,384]);
  assert.deepEqual(p.commands.slice(-2), [['sample','https://mixdrop.top'],['sample','https://mxdrop.st']]);
  p.report('https://mxdrop.st',[-2]);
  assert.deepEqual(p.run('sample'), [7,1,8,384]);
  p.report('https://mxdrop.st',sample);
  assert.deepEqual(p.run('sample'), [7,4,8,384,...sample]);
  p.close();
  p.run(9);
  assert.deepEqual(p.clicks, ['mixdrop','start','dsvplay']);
  assert.deepEqual(p.run('sample'), [7,1,9,384]);
});

test('Latanime waits for the player to become visible before an early change', () => {
  const p = directSite('latanime.org', ['dsvplay','mixdrop'], 'https://latanime.org/reproductor');
  p.frame.clientWidth = 0;
  assert.deepEqual(p.run('sample'), [7,0,9,384]);
  assert.deepEqual(p.commands, []);
  p.frame.clientWidth = 640;
  assert.deepEqual(p.run('sample'), [7,2,9,384]);
  p.run(8);
  assert.deepEqual(p.clicks, ['mixdrop','start']);
});

test('Anime-JL identifies BurstCloud by title, preserves repeated options and excludes VIP and hidden tabs', () => {
  const p = directSite('www.anime-jl.net', ['www.burstcloud.co','VIP','voe','voe','hidden'],
      'https://www.burstcloud.co/embed/video');
  p.tabs[4].clientWidth = 0;
  const mask = (1 << 6) | (1 << 14) | (1 << 15);
  p.report('https://voe.sx', [-1]);
  assert.deepEqual(p.run('sample'), [7,2,7,mask]);
  p.report('https://www.burstcloud.co', [1280,720,500,1400000,1,0]);
  assert.deepEqual(p.run('sample'), [7,4,7,mask,1280,720,500,1400000,1,0]);
  for (const cmd of [7,14,17,'15',22]) p.run(cmd);
  assert.deepEqual(p.clicks, []);
  p.run(16);
  assert.deepEqual(p.clicks, ['voe']);
  assert.deepEqual(p.run('sample'), [7,2,16,mask]);
});

test('AnimeD23 relays only from its own container and selects public server tabs', () => {
  const top = {}, posts = [], clicks = [];
  let receive;
  top.postMessage = (data, origin) => posts.push([Array.from(data.value),origin]);
  const tabs = ['1Byse','2Omega','3MEGA'].map((textContent,i) => ({
    textContent,clientWidth:38,clientHeight:38,
    classList:{contains: name => i === 0 && name === 'is-active' || i === 2 && name === 'embed-download-tab'},
    click() {clicks.push(i);},
  }));
  const document = {querySelectorAll:q=>q==='button.embed-tab'?tabs:[], querySelector:()=>null,
    addEventListener() {}, body:{innerText:''}};
  const ctx = vm.createContext({URL,document,top,parent:top,
    location:new URL('https://animed23.online'), window:{addEventListener(_,cb){receive=cb;}}});
  scripts.kFrameSetup.runInContext(ctx)(() => [1280,720,500,1400000,1,0], () => {}, () => {});
  const site = 'https://wvw.animed23.com';
  const send = (action,origin=site)=>receive({source:top,origin,data:{topic:'sameeri.episode.v1',action}});
  send(2,'https://animeyt.cc');
  send(3);
  send(2);
  send('sample');
  assert.deepEqual(clicks, [1]);
  assert.deepEqual(posts, [[[7,4,1,3,1280,720,500,1400000,1,0],site]]);
});

test('exposes only bounded playback counters, with at most one pending frame callback', () => {
  const v = media({getVideoPlaybackQuality: () => ({totalVideoFrames:255, droppedVideoFrames:3})});
  const run = page(v);
  assert.deepEqual([...run('kSample')], [1280,720,1500,30000,1,0,255,3]);
  delete v.getVideoPlaybackQuality;
  const pending = [];
  v.requestVideoFrameCallback = cb => pending.push(cb);
  assert.equal(run('kSample').length, 6);
  run('kSample');
  assert.equal(pending.length, 1);
  pending.pop()(0, {presentedFrames:254});
  assert.deepEqual([...run('kSample')].slice(-2), [254,-1]);
  assert.equal(pending.length, 1);
});

test('hide reduces preload and show restores it only for the player Eri paused', () => {
  const v = media({preload:'auto'}), paused = media({preload:'metadata',paused:true});
  const run = page(v,paused);
  run('kHide');
  assert.equal(v.preload, 'none');
  assert.equal(paused.preload, 'metadata');
  run('kShow');
  assert.equal(v.preload, 'auto');
  assert.equal(v.starts, 1);
  assert.equal(paused.starts, 0);
});

test('Latanime keeps OK unless the visible frame confirms the MEGA origin', () => {
  const p = directSite('latanime.org',['ok','mixdrop'],'https://latanime.org/reproductor');
  p.report('https://mega.nz.invalid',[]);
  p.report('https://mega.nz',[],{});
  assert.deepEqual(p.run('sample'), [7,2,4,136]);
  p.report('https://mega.nz',[1280,720,500,1400000,1,0,32,2]);
  assert.deepEqual(p.run('sample'), [7,4,3,132,1280,720,500,1400000,1,0,32,2]);
  p.run(4);
  assert.deepEqual(p.clicks, []);
});

test('only AnimeD23 Epsilon accepts the new exact iframe and forwards its frame counters', () => {
  const top = {}, posts = [], commands = [];
  top.postMessage = (message, origin) => posts.push([...message.value]);
  const leaf = {postMessage:(message,origin) => commands.push(origin)};
  const frame = {src:'https://peeplayer.com/player',contentWindow:leaf,clientWidth:640,clientHeight:360};
  const tab = {textContent:'5 Epsilon',clientWidth:60,clientHeight:20,
    classList:{contains:name=>name==='is-active'}};
  let receive;
  const ctx = vm.createContext({URL,top,parent:top,location:new URL('https://animed23.online'),
    window:{addEventListener(_,cb){receive=cb;}},setTimeout:()=>1,clearTimeout:()=>{},
    document:{querySelectorAll:q=>q==='iframe'?[frame]:[tab],querySelector:()=>null,
      addEventListener(){},body:{innerText:''}}});
  scripts.kFrameSetup.runInContext(ctx)(()=>[],()=>{},()=>{});
  receive({source:top,origin:'https://wvw.animed23.com',data:{topic:'sameeri.episode.v1',action:'sample'}});
  assert.deepEqual(commands,['https://peeplayer.com']);
  const value=[1920,1080,1300,900000,1,0,50,1];
  const report=(origin,source=leaf)=>receive({source,origin,data:{topic:'sameeri.episode.v1.media',value}});
  report('https://peeplayer.com.bad.example');
  report('https://peeplayer.com',{});
  report('https://ytplay.rpmvid.com');
  assert.deepEqual(posts,[]);
  report('https://peeplayer.com');
  assert.deepEqual(posts,[[7,4,5,16,...value]]);
  tab.textContent='1 Byse';
  report('https://peeplayer.com');
  assert.equal(posts.length,1);
});

test('uses a fixed Latanime provider prefix even when the frame never loads', () => {
  const p=directSite('latanime.org',['ok','mixdrop'],'https://latanime.org/reproductor');
  const set=value=>p.tabs[0].getAttribute=()=>btoa(value);
  set('https://mega.nz.example.invalid/player');
  assert.deepEqual(p.run('sample'),[7,2,4,136]);
  set('https://mega.nz/embed/example');
  assert.deepEqual(p.run('sample'),[7,2,3,132]);
});

test('recognizes the first exact SaveFiles and VOE labels but preserves numbered duplicates', () => {
  const p = directSite('anime-jl.net',['savefiles.com','Voe','savefiles.com','voe.sx'],'https://savefiles.com/embed/video');
  const mask=(1<<10)|(1<<11)|(1<<14)|(1<<15);
  assert.deepEqual(p.run('sample'),[7,2,11,mask]);
  p.run(12);
  assert.deepEqual(p.clicks,['Voe']);
});

test('only the exact BurstCloud terminal error fails a missing player and a valid video recovers', () => {
  const handlers = {}, messages = [];
  const top = {postMessage:data=>messages.push([...data.value])};
  const ctx = vm.createContext({window:{addEventListener:(n,f)=>{handlers[n]=f;}},
    top,parent:top,document:{addEventListener(){},body:{innerText:''}},
    location:new URL('https://www.burstcloud.co')});
  let value=[];
  scripts.kFrameSetup.runInContext(ctx)(()=>value,()=>{},()=>{});
  const read=()=>handlers.message({source:top, origin:'https://www.anime-jl.net',
    data:{topic:'sameeri.episode.v1.media',action:'sample'}});
  handlers.error({message:'unrelated exception'});
  read();
  assert.deepEqual(messages,[[]]);
  handlers.unhandledrejection({reason:{message:'File could not be reached'}});
  assert.deepEqual(messages.at(-1),[-1]);
  value=[1920,1080,300,1400000,1,0,7,1];
  read();
  assert.deepEqual(messages.at(-1),value);
});
