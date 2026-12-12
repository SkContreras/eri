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

// Act only on accessible media that was actually playing. Keep the marker
// on that element, check for position changes, and never read a URL.
// Native hide/mute still works when a provider keeps media in a private frame.
constexpr char kHide[] = R"JS((() => {
  const pending = Symbol.for('sameeri.episode.paused');
  for (const v of document.querySelectorAll('video,audio')) {
    if (v.paused || v.ended || v.readyState < 2) continue;
    v.pause();
    v[pending] = v.currentTime;
  }
})())JS";

constexpr char kShow[] = R"JS((() => {
  const pending = Symbol.for('sameeri.episode.paused');
  for (const v of document.querySelectorAll('video,audio')) {
    const at = v[pending];
    if (typeof at !== 'number') continue;
    delete v[pending];
    if (v.paused && !v.ended && v.readyState >= 2 && Math.abs(v.currentTime - at) < 0.25)
      v.play().catch(() => {});
  }
})())JS";

// Read numeric media properties only. A missing/opaque frame is unknown.
// No page scripts, storage, URLs, cookies or network responses are returned.
constexpr char kSample[] = R"JS((() => {
  const candidates = Array.from(document.querySelectorAll('video')).slice(0,16);
  const v = candidates.filter(e => e.videoWidth && e.videoHeight && e.readyState >= 2)
    .sort((a,b) => Number(a.paused)-Number(b.paused) ||
      b.clientWidth*b.clientHeight - a.clientWidth*a.clientHeight)[0];
  if (!v) return [];
  return [v.videoWidth, v.videoHeight, Math.floor(v.currentTime*1000),
    Number.isFinite(v.duration) ? Math.floor(v.duration*1000) : 0,
    v.paused ? 0 : 1, v.ended ? 1 : 0];
})())JS";
}  // namespace episode_web
