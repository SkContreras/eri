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
  document[Symbol.for('sameeri.episode.frame')]?.('hide');
  const pending = Symbol.for('sameeri.episode.paused');
  for (const v of document.querySelectorAll('video,audio')) {
    if (v.paused || v.ended || v.readyState < 2) continue;
    v.pause();
    v[pending] = v.currentTime;
  }
})())JS";

constexpr char kShow[] = R"JS((() => {
  document[Symbol.for('sameeri.episode.frame')]?.('show');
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
  const frame = document[Symbol.for('sameeri.episode.frame')]?.('sample');
  if (frame) return frame;
  const candidates = Array.from(document.querySelectorAll('video')).slice(0,16);
  const v = candidates.filter(e => e.videoWidth && e.videoHeight && e.readyState >= 2)
    .sort((a,b) => Number(a.paused)-Number(b.paused) ||
      b.clientWidth*b.clientHeight - a.clientWidth*a.clientHeight)[0];
  if (!v) return candidates.some(e => e.error) ? [-1] : [];
  return [v.videoWidth, v.videoHeight, Math.floor(v.currentTime*1000),
    Number.isFinite(v.duration) ? Math.floor(v.duration*1000) : 0,
    v.paused ? 0 : 1, v.ended ? 1 : 0];
})())JS";

// Only the AnimeYT document and its direct MyTsumi frame participate.
// No app bridge is exposed. Only bounded numeric playback observations cross
// the origin boundary. Server buttons are chosen by the user, never crawled.
constexpr char kFrameSetup[] = R"JS(((sample, hide, show) => {
  const local = location.hostname === '127.0.0.1';
  const site = local ? location.origin : 'https://animeyt.cc';
  const player = local ? location.origin : 'https://mytsumi.com';
  const topic = 'sameeri.episode.v1';
  const key = Symbol.for('sameeri.episode.frame');
  if (window === top && location.origin === site) {
    const frame = () => {
      for (const f of document.querySelectorAll('main iframe, article iframe')) {
        if (!f.clientWidth || !f.clientHeight || !f.src) continue;
        try { if (new URL(f.src).origin === player) return f.contentWindow; } catch (_) {}
      }
    };
    let latest, sender, at = 0;
    window.addEventListener('message', event => {
      if (event.origin !== player || event.data?.topic !== topic ||
          !event.source || event.source !== frame()) return;
      const v = event.data.value;
      if (!Array.isArray(v) || (v.length !== 4 && v.length !== 10) ||
          !v.every(Number.isSafeInteger) || v[0] !== 7) return;
      latest = v;
      sender = event.source;
      at = Date.now();
    });
    document[key] = action => {
      const child = frame();
      if (!child) return null;
      if (typeof action === 'number' || action === 'hide') latest = null;
      child.postMessage({topic, action}, player);
      return child === sender && latest && Date.now() - at < 13000 ? latest : [7,0,0,0];
    };
    return;
  }
  if (window === top || parent !== top || location.origin !== player) return;
  const names = ['byse','omega','mega','ok','epsilon','abyss'];
  const available = () => {
    const entries = [];
    for (const b of document.querySelectorAll('button.mytsumi-tab')) {
      if (b.disabled || !b.clientWidth || !b.clientHeight ||
          b.classList.contains('mytsumi-download-tab')) continue;
      const name = b.textContent.toLowerCase().replace(/^\s*\d+\s*/, '').trim();
      const id = names.indexOf(name) + 1;
      if (id) entries.push([id,b]);
    }
    return entries;
  };
  function report() {
    let mask = 0, current = 0;
    for (const [id,b] of available()) {
      mask |= 1 << (id-1);
      if (b.classList.contains('is-active')) current = id;
    }
    const v = sample();
    const intro = document.querySelector('a#mytsumi-intro-play');
    const failed = v[0] === -1 || (!v.length && mask &&
      /no se pudo cargar esta fuente/i.test((document.body?.innerText || '').slice(0,1800)));
    const phase = failed ? 3 : v.length === 6 ? 4 : intro?.clientWidth ? 1 : 2;
    const value = [7,phase,current,mask];
    if (phase === 4) value.push(...v);
    parent.postMessage({topic, value}, site);
  }
  window.addEventListener('message', event => {
    if (event.source !== parent || event.origin !== site || event.data?.topic !== topic) return;
    const cmd = event.data.action;
    if (cmd === 'hide') return hide();
    if (cmd === 'show') return show();
    if (Number.isInteger(cmd) && cmd >= 1 && cmd <= names.length) {
      const entry = available().find(([id]) => id === cmd);
      if (entry && !entry[1].classList.contains('is-active')) entry[1].click();
      return;
    }
    if (cmd === 'sample') report();
  });
  for (const name of ['playing','pause','ended','error']) {
    document.addEventListener(name, event => {
      if (event.target?.tagName === 'VIDEO') report();
    }, true);
  }
}))JS";

inline std::string FrameScript() {
  return std::string(kFrameSetup) + "(()=>" + kSample + ",()=>" + kHide +
      ",()=>" + kShow + ");";
}

inline std::string PickServer(int id) {
  if (id < 1 || id > 6) return "false";
  return "document[Symbol.for('sameeri.episode.frame')]?.(" + std::to_string(id) + ");";
}
}  // namespace episode_web
