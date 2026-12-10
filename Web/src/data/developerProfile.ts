export type DeveloperProfile = {
  followers: number;
  avatarUrl: string;
};

type ProfileRequest = (signal: AbortSignal) => Promise<DeveloperProfile>;
type PendingProfile = {
  controller: AbortController;
  consumers: number;
  promise: Promise<DeveloperProfile>;
};

async function fetchDeveloperProfile(signal: AbortSignal): Promise<DeveloperProfile> {
  const response = await fetch('https://api.github.com/users/jephersonRD', { signal });
  if (!response.ok) throw new Error(`GitHub profile: HTTP ${response.status}`);
  const data: unknown = await response.json();
  if (typeof data !== 'object' || data === null || !('followers' in data) ||
      typeof data.followers !== 'number' || !Number.isInteger(data.followers) || data.followers < 0) {
    throw new Error('GitHub returned an invalid profile');
  }
  return {
    followers: data.followers,
    avatarUrl: 'avatar_url' in data && typeof data.avatar_url === 'string' ? data.avatar_url : '',
  };
}

/// One public profile, one in-flight request, and no background refresh timer.
export function createDeveloperProfileCache(
  request: ProfileRequest = fetchDeveloperProfile,
  now: () => number = Date.now,
  maxAge = 60_000,
) {
  let cached: DeveloperProfile | null = null;
  let expiresAt = 0;
  let pending: PendingProfile | null = null;

  function read() {
    if (now() >= expiresAt) cached = null;
    return cached;
  }

  function acquire() {
    const value = read();
    if (value !== null) {
      return { promise: Promise.resolve(value), release() {} };
    }
    if (pending === null) {
      const controller = new AbortController();
      const entry: PendingProfile = {
        controller,
        consumers: 0,
        promise: Promise.resolve().then(() => request(controller.signal)).then(profile => {
          controller.signal.throwIfAborted();
          if (pending === entry) {
            cached = profile;
            expiresAt = now() + maxAge;
          }
          return profile;
        }).finally(() => {
          if (pending === entry) pending = null;
        }),
      };
      pending = entry;
    }
    const entry = pending;
    entry.consumers++;
    let released = false;
    return {
      promise: entry.promise,
      release() {
        if (released) return;
        released = true;
        entry.consumers--;
        // A route handoff or StrictMode remount can reuse the request this turn.
        queueMicrotask(() => {
          if (entry.consumers === 0 && pending === entry) {
            pending = null;
            entry.controller.abort();
          }
        });
      },
    };
  }

  return { read, acquire };
}

export const developerProfileCache = createDeveloperProfileCache();
