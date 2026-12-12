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
  const candidates = Array.from(document.querySelectorAll('video')).slice(0,16)
    .filter(e => e.clientWidth > 0 && e.clientHeight > 0);
  const v = candidates.filter(e => e.videoWidth && e.videoHeight && e.readyState >= 2)
    .sort((a,b) => Number(a.paused)-Number(b.paused) ||
      b.clientWidth*b.clientHeight - a.clientWidth*a.clientHeight)[0];
  if (!v) return candidates.some(e => e.error) ? [-1] : [];
  return [v.videoWidth, v.videoHeight, Math.floor(v.currentTime*1000),
    Number.isFinite(v.duration) ? Math.floor(v.duration*1000) : 0,
    v.paused ? 0 : 1, v.ended ? 1 : 0];
})())JS";

// AnimeYT receives reports only from its visible MyTsumi player. Providers
// embedded one level deeper may only report to their direct parent.
// No app bridge is exposed. Only bounded numeric playback observations cross
// the origin boundary. Server buttons are chosen by the user, never crawled.
constexpr char kFrameSetup[] = R"JS(((sample, hide, show) => {
  // A document can be reached both by the creation script and a native
  // frame-ready callback. Keep exactly one set of listeners per document.
  const installed = Symbol.for('sameeri.episode.observing');
  if (document[installed]) return;
  document[installed] = true;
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
  if (window === top) return;
  const providers = [null, 'https://bysesukior.com', null, 'https://mega.nz',
    'https://ok.ru', 'https://ytplay.rpmvid.com', 'https://player.abyssplayer.com'];
  const mediaTopic = topic + '.media';
  const watchChanges = send => {
    for (const name of ['playing','pause','ended','error']) {
      document.addEventListener(name, event => {
        if (event.target?.tagName === 'VIDEO') send();
      }, true);
    }
  };
  const validMedia = v => Array.isArray(v) && (v.length === 0 ||
    (v.length === 1 && v[0] === -1) || (v.length === 6 && v.every(Number.isSafeInteger)));
  const hasError = () => /no se pudo cargar esta fuente|la fuente del v[ií]deo no est[aá] disponible|site unavailable/i
    .test((document.body?.innerText || '').slice(0,1800));
  if (parent !== top) {
    if (parent.parent !== top || (!local && !providers.includes(location.origin))) return;
    const send = () => {
      const v = sample();
      if (validMedia(v)) parent.postMessage({topic:mediaTopic, value:!v.length && hasError() ? [-1] : v}, player);
    };
    window.addEventListener('message', event => {
      if (event.origin !== player || event.source !== parent ||
          event.data?.topic !== mediaTopic) return;
      const cmd = event.data.action;
      if (cmd === 'sample') send();
      if (cmd === 'hide') hide();
      if (cmd === 'show') show();
    });
    watchChanges(send);
    return;
  }
  if (location.origin !== player) return;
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
  function selection() {
    let mask = 0, current = 0;
    for (const [id,b] of available()) {
      mask |= 1 << (id-1);
      if (b.classList.contains('is-active')) current = id;
    }
    const origin = local && providers[current] ? location.origin : providers[current];
    if (origin) {
      for (const f of document.querySelectorAll('iframe')) {
        if (!f.clientWidth || !f.clientHeight || !f.src || !f.contentWindow) continue;
        try {
          if (new URL(f.src).origin === origin) return {mask,current,origin,child:f.contentWindow};
        } catch (_) {}
      }
    }
    return {mask,current};
  }
  // Same-origin frames can expose their media even if a dynamically added
  // document did not receive the native creation script. A cross-origin or
  // sandboxed frame has no accessible contentDocument and stays unverified.
  const accessible = state => {
    if (state.origin !== location.origin) return null;
    try {
      const doc = state.child?.document;
      if (doc && doc.location.origin === state.origin) return doc;
    } catch (_) {}
    return null;
  };
  function report({mask,current}, v) {
    const intro = document.querySelector('a#mytsumi-intro-play');
    const failed = v[0] === -1 || (!v.length && mask && hasError());
    const phase = failed ? 3 : v.length === 6 ? 4 : intro?.clientWidth ? 1 : 2;
    const value = [7,phase,current,mask];
    if (phase === 4) value.push(...v);
    parent.postMessage({topic, value}, site);
  }
  // A slow or opaque provider should leave its selector available, but an
  // empty placeholder must never follow a fresher playback report.
  let pending;
  function cancelPending() {
    if (pending != null) clearTimeout(pending);
    pending = null;
  }
  window.addEventListener('message', event => {
    if (event.data?.topic === mediaTopic && event.source && event.source !== parent) {
      // Re-evaluate on receipt. A previous provider may still be responding.
      const state = selection();
      if (event.origin !== state.origin || event.source !== state.child) return;
      const v = event.data.value;
      if (!validMedia(v)) return;
      cancelPending();
      report(state, v);
      return;
    }
    if (event.source !== parent || event.origin !== site || event.data?.topic !== topic) return;
    const cmd = event.data.action;
    if (cmd === 'sample' || cmd === 'hide' || cmd === 'show') {
      cancelPending();
      const state = selection();
      if (state.child) {
        if (cmd === 'sample') {
          pending = setTimeout(() => {
            pending = null;
            const now = selection();
            if (now.child !== state.child || now.current !== state.current) return;
            const doc = accessible(now);
            report(now, doc ? sample(doc) : []);
          }, 350);
        }
        if (cmd !== 'sample') {
          const doc = accessible(state);
          if (doc) cmd === 'hide' ? hide(doc) : show(doc);
        }
        state.child.postMessage({topic:mediaTopic, action:cmd}, state.origin);
      }
      if (cmd === 'hide') return hide();
      if (cmd === 'show') return show();
      if (!state.child) report(state, sample());
      return;
    }
    if (Number.isInteger(cmd) && cmd >= 1 && cmd <= names.length) {
      const entry = available().find(([id]) => id === cmd);
      if (entry && !entry[1].classList.contains('is-active')) {
        cancelPending();
        entry[1].click();
      }
      return;
    }
  });
  watchChanges(() => {
    const state = selection();
    if (!state.child) report(state, sample());
  });
}))JS";

inline std::string FrameScript() {
  return std::string("(()=>{const start=()=>{") + kFrameSetup +
      "((document=window.document)=>" + kSample +
      ",(document=window.document)=>" + kHide +
      ",(document=window.document)=>" + kShow + ");};"
      "if(document.readyState==='loading') document.addEventListener('DOMContentLoaded',start,{once:true});"
      "else start();})();";
}

inline std::string PickServer(int id) {
  if (id < 1 || id > 6) return "false";
  return "document[Symbol.for('sameeri.episode.frame')]?.(" + std::to_string(id) + ");";
}
}  // namespace episode_web
