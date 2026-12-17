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

inline bool ObservedSite(const std::string& prefix) {
  return prefix == "https://animeyt.cc/" || prefix == "https://wvw.animed23.com/" ||
         prefix == "https://www.anime-jl.net/" || prefix == "https://anime-jl.net/" ||
         prefix == "https://latanime.org/" || prefix == "https://www.latanime.org/" ||
         prefix.rfind("http://127.0.0.1:", 0) == 0;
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

// Only the selected visible player can supply a numeric report. No host
// objects are installed. Commands name fixed, public server controls only.
// [7, phase, server id, offered mask, ...optional video sample]
// Phases: 0 discovering, 1 needs a gesture, 2 loading, 3 failed, 4 media.
constexpr char kFrameSetup[] = R"JS(((sample, hide, show) => {
  // A document can be reached both by the creation script and a native
  // frame-ready callback. Keep exactly one set of listeners per document.
  const installed = Symbol.for('sameeri.episode.observing');
  if (document[installed]) return;
  document[installed] = true;
  const local = location.hostname === '127.0.0.1';
  const d23 = location.origin === 'https://wvw.animed23.com' ||
    location.origin === 'https://animed23.online';
  const site = local ? location.origin : d23 ? 'https://wvw.animed23.com' : 'https://animeyt.cc';
  const player = local ? location.origin : d23 ? 'https://animed23.online' : 'https://mytsumi.com';
  const topic = 'sameeri.episode.v1';
  const key = Symbol.for('sameeri.episode.frame');
  if (window === top && location.origin === site) {
    const frame = () => {
      const selector = d23 ? '#embed_holder iframe.d23-player-frame' : 'main iframe, article iframe';
      for (const f of document.querySelectorAll(selector)) {
        if (!f.clientWidth || !f.clientHeight || !f.src) continue;
        try { if (new URL(f.src).origin === player) return f.contentWindow; } catch (_) {}
      }
    };
    let latest, sender, at = 0;
    window.addEventListener('message', event => {
      if (event.origin !== player || event.data?.topic !== topic ||
          !event.source || event.source !== frame()) return;
      const v = event.data.value;
      if (!Array.isArray(v) || (v.length !== 4 && v.length !== 10 && v.length !== 12) ||
          !v.every(Number.isSafeInteger) || v[0] !== 7 || v[2] > 6 || v[3] > 63) return;
      latest = v;
      sender = event.source;
      at = Date.now();
    });
    document[key] = action => {
      const child = frame();
      if (!child) return null;
      if (typeof action === 'number' || action === 'hide') latest = null;
      child.postMessage({topic, action}, player);
      return child === sender && latest && Date.now() - at < 18000 ? latest : [7,0,0,0];
    };
    return;
  }
  const providers = [null, 'https://bysesukior.com', null, 'https://mega.nz',
    'https://ok.ru', 'https://ytplay.rpmvid.com', 'https://player.abyssplayer.com'];
  const epsilonD23 = 'https://peeplayer.com';
  const mediaTopic = topic + '.media';
  const watchChanges = send => {
    for (const name of ['playing','pause','ended','error']) {
      document.addEventListener(name, event => {
        if (event.target?.tagName === 'VIDEO') send();
      }, true);
    }
  };
  const isVideo = v => v.length === 6 || v.length === 8;
  const validMedia = v => Array.isArray(v) && (v.length === 0 ||
    (v.length === 1 && (v[0] === -1 || v[0] === -2)) || (isVideo(v) && v.every(Number.isSafeInteger)));
  const hasError = () => {
    // Navigation timing is read inside the provider document only. Some
    // engines expose a zero status or no document for a blocked iframe.
    const status = window.performance?.getEntriesByType?.('navigation')?.[0]?.responseStatus;
    if (status >= 400 && status <= 599) return true;
    return /no se pudo cargar esta fuente|la fuente del v[ií]deo no est[aá] disponible|site unavailable|video (?:has been removed|not found|is unavailable)|file (?:was deleted|not found|could not be reached)|^\s*(?:403 forbidden|503 service unavailable|access denied)\b|error loading media|this video cannot be played/i
      .test((document.body?.innerText || '').slice(0,1800));
  };
  const visible = e => !!(e?.clientWidth && e.clientHeight);
  const jlSites = ['https://www.anime-jl.net','https://anime-jl.net'];
  const latSites = ['https://latanime.org','https://www.latanime.org'];
  const jl = jlSites.includes(location.origin);
  const lat = latSites.includes(location.origin);
  // Keep IDs in sync with WebServer. JL may repeat a host for different
  // mirrors. Preserve the option number instead of merging those buttons.
  const latNames = {byse:1, ok:4, mixdrop:8, dsvplay:9, hexload:10, savefiles:11, voe:12};
  const latHosts = {
    1:['bysewihe.com'], 3:['mega.nz','ok.ru'], 4:['mega.nz','ok.ru'], 8:['mixdrop.top','mxdrop.st'],
    9:['playmogo.com'], 10:['hexload.com'], 11:['savefiles.com'], 12:['voe.sx']
  };
  const jlHosts = ['bysezoxexe.com','www.burstcloud.co','voe.sx','luluvid.com',
    'dintezuvio.com','hglink.to','savefiles.com','listeamed.net','anime.upns.pro',
    'gupload.site','hgcloud.to'];
  if (window === top) {
    if (!jl && !lat) return;
    // Only inspect the fixed provider prefix. Never decode a link or key,
    // navigate to an attribute, or pass page text to the native application.
    const actualHost = new WeakMap();
    const isMega = button => {
      if (actualHost.has(button)) return actualHost.get(button) === 3;
      const encoded = button.getAttribute?.('data-player');
      if (!encoded || encoded.length < 24) return false;
      try { return atob(encoded.slice(0,24)).startsWith('https://mega.nz/'); }
      catch (_) { return false; }
    };
    function selection() {
      const tabs = new Map();
      let current = 0, mask = 0;
      const selector = jl ? '.CapiTnv li a[data-index][href="#"]' : 'a.play-video.repro-item.cap:not([href])';
      for (const button of document.querySelectorAll(selector)) {
        if (!visible(button) || button.matches('.open-vip-modal,.disabled,[disabled],[aria-disabled="true"]')) continue;
        let id;
        if (jl) {
          const index = button.getAttribute('data-index');
          if (!/^[0-8]$/.test(index)) continue;
          const title = button.parentElement.title || button.parentElement.getAttribute('data-original-title');
          const named = title === 'www.burstcloud.co' ? 7 : title === 'savefiles.com' ? 11 :
            title === 'Voe' || title === 'voe.sx' ? 12 : 0;
          id = named && !tabs.has(named) ? named : 13 + Number(index);
        } else {
          id = latNames[button.textContent.toLowerCase().trim()];
          if (!Number.isInteger(id)) continue;
          if (id === 4 && isMega(button)) id = 3;
        }
        if (tabs.has(id)) continue;
        tabs.set(id,button);
        mask |= 1 << (id-1);
        if ((jl ? button.parentElement : button).classList.contains('active')) current = id;
      }
      const frame = document.querySelector(jl ? '#video_box iframe' : '.player .ifplay iframe');
      const start = lat && document.querySelector('.player img#start');
      const state = {tabs,current,mask,start};
      if (!current || !visible(frame) || !frame.src || !frame.contentWindow) return state;
      let origin;
      try { origin = new URL(frame.src).origin; } catch (_) { return state; }
      // Latanime redirects its own iframe to the selected host. Use exact
      // target origins for both the initial provider and its known redirects.
      const origins = jl ? jlHosts.map(h => 'https://' + h).filter(o => o === origin)
                         : latHosts[current].map(h => 'https://' + h);
      if (lat && origin !== location.origin && !origins.includes(origin)) return state;
      return {...state, child:frame.contentWindow, origins};
    }
    let latest;
    window.addEventListener('message', event => {
      if (event.data?.topic !== mediaTopic || !event.source || !validMedia(event.data.value)) return;
      const {child,current,origins,tabs} = selection();
      if (event.source !== child || !origins?.includes(event.origin)) return;
      let provider = current;
      if (lat && (current === 4 || current === 3)) {
        const button = tabs.get(current);
        provider = event.origin === 'https://mega.nz' ? 3 : 4;
        actualHost.set(button, provider);
      }
      latest = {child,current:provider,origin:event.origin,value:event.data.value,at:Date.now()};
    });
    document[key] = action => {
      const {tabs,current,mask,child,origins,start} = selection();
      if (!mask) return null;
      if (Number.isInteger(action)) {
        const button = tabs.get(action);
        if (button && current !== action) {
          latest = null;
          button.click();
          // Restore the open player only if the user had already opened it.
          const next = selection();
          if (child && next.current === action && visible(next.start)) next.start.click();
        }
        return;
      }
      if (action === 'hide') latest = null;
      if (child) {
        const known = action === 'sample' && latest?.child === child && latest.current === current &&
          origins.includes(latest.origin) && Date.now() - latest.at < 5000;
        for (const origin of known ? [latest.origin] : origins)
          child.postMessage({topic:mediaTopic,action},origin);
      }
      const v = child && latest?.child === child && latest.current === current &&
        origins.includes(latest.origin) && Date.now() - latest.at < 18000 ? latest.value : [];
      // Latanime hides the iframe during its opening animation. Changing
      // tabs then would remove the player before its start control is ready.
      const phase = isVideo(v) ? 4 : v[0] === -1 ? 3 :
        v[0] === -2 || visible(start) ? 1 : lat && !child ? 0 : 2;
      return [7,phase,current,mask,...(phase === 4 ? v : [])];
    };
    return;
  }
  if (parent !== top || (!local && location.origin !== player)) {
    const parents = [];
    if (parent !== top && parent.parent === top) {
      if (local) parents.push(location.origin);
      else if (location.origin === epsilonD23) parents.push('https://animed23.online');
      else if (providers.includes(location.origin)) parents.push('https://mytsumi.com','https://animed23.online');
    } else if (parent === top) {
      if (jlHosts.some(h => 'https://' + h === location.origin)) parents.push(...jlSites);
      if (Object.values(latHosts).flat().some(h => 'https://' + h === location.origin)) parents.push(...latSites);
    }
    if (!parents.length) return;
    let recipient, missingFile = false;
    const send = () => {
      if (!recipient) return;
      let v = sample();
      if (!validMedia(v)) return;
      if (isVideo(v)) missingFile = false;
      if ((!v.length && (missingFile || hasError())) || visible(document.querySelector?.(
          '.jw-state-error .jw-error-msg,.vjs-error .vjs-error-display'))) v = [-1];
      if (!v.length && visible(document.querySelector?.(
          '.vjs-big-play-button,.jw-state-idle .jw-icon-display,.plyr__control--overlaid'))) v = [-2];
      parent.postMessage({topic:mediaTopic, value:v}, recipient);
    };
    window.addEventListener('message', event => {
      if (event.source !== parent || !parents.includes(event.origin) ||
          event.data?.topic !== mediaTopic) return;
      const cmd = event.data.action;
      if (cmd === 'sample') { recipient = event.origin; send(); }
      if (cmd === 'hide') { recipient = null; hide(); }
      if (cmd === 'show') show();
    });
    // BurstCloud can reject a media request without rendering an error.
    // Match only its terminal failure, never unrelated script/network noise.
    if (location.origin === 'https://www.burstcloud.co') {
      const unavailable = message => {
        if (typeof message === 'string' && /^(?:Error: )?file could not be reached[.]?$/i.test(message)) {
          missingFile = true;
          send();
        }
      };
      window.addEventListener('error', e => unavailable(e.message));
      window.addEventListener('unhandledrejection', e => unavailable(e.reason?.message ?? e.reason));
    }
    watchChanges(send);
    return;
  }
  if (location.origin !== player) return;
  const names = ['byse','omega','mega','ok','epsilon','abyss'];
  const available = () => {
    const entries = [];
    for (const b of document.querySelectorAll(d23 ? 'button.embed-tab' : 'button.mytsumi-tab')) {
      if (b.disabled || !b.clientWidth || !b.clientHeight ||
          b.classList.contains(d23 ? 'embed-download-tab' : 'mytsumi-download-tab')) continue;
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
          const actual = new URL(f.src).origin;
          if (actual === origin || (d23 && current === 5 && actual === epsilonD23))
            return {mask,current,origin:actual,child:f.contentWindow};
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
    const intro = document.querySelector(d23 ? 'a#embed-intro-play' : 'a#mytsumi-intro-play');
    const failed = v[0] === -1 || (!v.length && mask && hasError());
    const phase = failed ? 3 : isVideo(v) ? 4 : v[0] === -2 || intro?.clientWidth ? 1 : 2;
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
            if (now.child !== state.child || now.current !== state.current || now.origin !== state.origin) return;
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
  if (id < 1 || id > 21) return "false";
  return "document[Symbol.for('sameeri.episode.frame')]?.(" + std::to_string(id) + ");";
}
}  // namespace episode_web
