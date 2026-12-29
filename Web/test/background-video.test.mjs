import assert from 'node:assert/strict';
import { test } from 'node:test';
import { backgroundPlayback } from '../src/components/backgroundPlayback.ts';

function fixture({ reduced = false, saveData = false, hidden = false, legacy = false } = {}) {
  const motion = Object.assign(new EventTarget(), { matches: reduced });
  const network = Object.assign(new EventTarget(), { saveData });
  const events = [];
  let intersect;
  const page = Object.assign(new EventTarget(), {
    hidden,
    defaultView: {
      navigator: legacy ? {} : { connection: network },
      matchMedia: () => motion,
      IntersectionObserver: legacy ? undefined : class {
        constructor(cb) { intersect = isIntersecting => cb([{ isIntersecting }]); }
        observe() {}
        disconnect() { events.push('disconnect'); }
      },
    },
  });
  let source;
  const video = {
    ownerDocument: page,
    paused: true,
    set src(value) { source = value; events.push('source'); },
    hasAttribute: name => name === 'src' && source != null,
    removeAttribute() { source = undefined; },
    load() { events.push('release'); },
    async play() { this.paused = false; events.push('play'); },
    pause() { this.paused = true; events.push('pause'); },
  };
  const stop = backgroundPlayback(video);
  return { video, page, motion, network, events, intersect, stop };
}

test('offscreen and hidden video never loads until visible, then resumes without a new source', () => {
  const f = fixture({ hidden: true });
  f.intersect(true);
  f.intersect(false);
  f.page.hidden = false;
  f.page.dispatchEvent(new Event('visibilitychange'));
  assert.deepEqual(f.events, []);
  f.intersect(true);
  f.intersect(true);
  f.page.hidden = true;
  f.page.dispatchEvent(new Event('visibilitychange'));
  f.page.hidden = false;
  f.page.dispatchEvent(new Event('visibilitychange'));
  f.intersect(false);
  assert.deepEqual(f.events, ['source', 'play', 'pause', 'play', 'pause']);
  f.stop();
});

for (const setting of ['saveData', 'reduced']) {
  test(`${setting} prevents the initial transfer and releases active media`, () => {
    const f = fixture({ [setting]: true });
    f.intersect(true);
    assert.deepEqual(f.events, []);
    const [target, key] = setting === 'saveData' ? [f.network, 'saveData'] : [f.motion, 'matches'];
    target[key] = false;
    target.dispatchEvent(new Event('change'));
    assert.equal(f.video.hasAttribute('src'), true);
    target[key] = true;
    target.dispatchEvent(new Event('change'));
    assert.deepEqual(f.events, ['source', 'play', 'pause', 'release']);
    assert.equal(f.video.hasAttribute('src'), false);
    f.stop();
  });
}

test('navigation releases the decoder and ignores a queued observation', () => {
  const f = fixture();
  f.intersect(true);
  f.stop();
  f.intersect(true);
  f.page.dispatchEvent(new Event('visibilitychange'));
  f.motion.dispatchEvent(new Event('change'));
  f.network.dispatchEvent(new Event('change'));
  assert.deepEqual(f.events, ['source', 'play', 'disconnect', 'pause', 'release']);
});

test('visibility changes still pause playback without optional browser APIs', () => {
  const f = fixture({ legacy: true });
  assert.deepEqual(f.events, ['source', 'play']);
  f.page.hidden = true;
  f.page.dispatchEvent(new Event('visibilitychange'));
  assert.equal(f.video.paused, true);
  f.stop();
});
