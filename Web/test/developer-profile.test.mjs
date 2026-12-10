import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createDeveloperProfileCache } from '../src/data/developerProfile.ts';

const profile = { followers: 123, avatarUrl: 'https://example.invalid/avatar.png' };
function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((ok, fail) => { resolve = ok; reject = fail; });
  return { promise, resolve, reject };
}

test('concurrent consumers and a route handoff share one request', async () => {
  const pending = deferred();
  let calls = 0;
  let signal;
  const cache = createDeveloperProfileCache(nextSignal => {
    calls++;
    signal = nextSignal;
    return pending.promise;
  });
  const first = cache.acquire();
  first.release();
  const second = cache.acquire();
  await Promise.resolve();
  assert.equal(calls, 1);
  assert.equal(signal.aborted, false);
  assert.equal(first.promise, second.promise);
  pending.resolve(profile);
  assert.deepEqual(await second.promise, profile);
  second.release();
  const cached = cache.acquire();
  assert.deepEqual(await cached.promise, profile);
  assert.equal(calls, 1);
});

test('only the final consumer releases active HTTP work', async () => {
  const pending = deferred();
  let signal;
  const cache = createDeveloperProfileCache(nextSignal => {
    signal = nextSignal;
    return pending.promise;
  });
  const first = cache.acquire();
  const second = cache.acquire();
  await Promise.resolve();
  first.release();
  await Promise.resolve();
  assert.equal(signal.aborted, false);
  second.release();
  await Promise.resolve();
  assert.equal(signal.aborted, true);
  // Even a transport that resolves after abort must not refill the cache.
  const rejected = assert.rejects(second.promise, { name: 'AbortError' });
  pending.resolve(profile);
  await rejected;
  assert.equal(cache.read(), null);
});

test('expired data is refreshed and failures are not cached', async () => {
  let clock = 0;
  let calls = 0;
  const cache = createDeveloperProfileCache(async () => {
    calls++;
    if (calls === 2) throw new Error('offline');
    return { ...profile, followers: calls };
  }, () => clock, 100);
  const first = cache.acquire();
  assert.equal((await first.promise).followers, 1);
  first.release();
  clock = 100;
  assert.equal(cache.read(), null);
  const failed = cache.acquire();
  await assert.rejects(failed.promise, /offline/);
  failed.release();
  const retry = cache.acquire();
  assert.equal((await retry.promise).followers, 3);
  retry.release();
  assert.equal(calls, 3);
});
