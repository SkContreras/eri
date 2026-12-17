#pragma once
#include <string>

// Flutter supplies a canonical HTTPS origin including the trailing slash.
// Never grant an episode page a JS bridge, an app scheme or host objects.
namespace episode_web {
template <class Text>
bool Allowed(const Text& prefix, const Text& url) {
  return !prefix.empty() && prefix.back() == '/' &&
         url.compare(0, prefix.size(), prefix) == 0;
}

namespace media {
// Act only on accessible media that was actually playing. Keep the marker
// on that element, check for position changes, and never read a URL.
// Native hide/mute still works when a provider keeps media in a private frame.
constexpr char kHide[] = R"JS((() => {
  document[Symbol.for('sameeri.episode.frame')]?.('hide');
  const pending = Symbol.for('sameeri.episode.paused');
  for (const v of document.querySelectorAll('video,audio')) {
    if (v.paused || v.ended || v.readyState < 2) continue;
    v.pause();
    v[pending] = {time:v.currentTime, preload:v.preload};
    // A hint only. Calling load() here would lose the current buffer/position.
    if (typeof v.preload === 'string') v.preload = 'none';
  }
})())JS";

constexpr char kShow[] = R"JS((() => {
  document[Symbol.for('sameeri.episode.frame')]?.('show');
  const pending = Symbol.for('sameeri.episode.paused');
  for (const v of document.querySelectorAll('video,audio')) {
    const saved = v[pending];
    if (typeof saved?.time !== 'number') continue;
    delete v[pending];
    if (v.preload === 'none' && typeof saved.preload === 'string') v.preload = saved.preload;
    if (v.paused && !v.ended && v.readyState >= 2 && Math.abs(v.currentTime - saved.time) < 0.25)
      v.play().catch(() => {});
  }
})())JS";

// Read numeric media properties only. A missing/opaque frame is unknown.
// No page scripts, storage, URLs, cookies or network responses are returned.
constexpr char kSample[] = R"JS((() => {
  const frame = document[Symbol.for('sameeri.episode.frame')]?.('sample');
  if (frame) return frame;
  const candidates = Array.from(document.querySelectorAll('video')).slice(0,16)
    .filter(e => e.clientWidth >= 120 && e.clientHeight >= 68);
  const v = candidates.filter(e => !e.error && e.videoWidth && e.videoHeight && e.readyState >= 2)
    .sort((a,b) => Number(a.paused)-Number(b.paused) ||
      b.clientWidth*b.clientHeight - a.clientWidth*a.clientHeight)[0];
  if (!v) return candidates.some(e => e.error) ? [-1] : [];
  const value = [v.videoWidth, v.videoHeight, Math.floor(v.currentTime*1000),
    Number.isFinite(v.duration) ? Math.floor(v.duration*1000) : 0,
    v.paused ? 0 : 1, v.ended ? 1 : 0];
  // Use counters from the selected video. On engines without usable quality
  // counters, request at most one callback between samples, never a frame loop.
  try {
    const q = v.getVideoPlaybackQuality?.();
    if (Number.isSafeInteger(q?.totalVideoFrames) && q.totalVideoFrames > 0 &&
        Number.isSafeInteger(q.droppedVideoFrames) && q.droppedVideoFrames >= 0 &&
        q.droppedVideoFrames <= q.totalVideoFrames) {
      value.push(q.totalVideoFrames, q.droppedVideoFrames);
    } else if (typeof v.requestVideoFrameCallback === 'function') {
      const key = Symbol.for('sameeri.episode.presented');
      const state = v[key] || (v[key] = {pending:false, count:0});
      if (!state.pending && !v.paused && !v.ended) {
        state.pending = true;
        v.requestVideoFrameCallback((_, metadata) => {
          state.pending = false;
          state.count = metadata.presentedFrames;
        });
      }
      if (Number.isSafeInteger(state.count) && state.count > 0) value.push(state.count, -1);
    }
  } catch (_) {}
  return value;
})())JS";
}  // namespace media
}  // namespace episode_web
