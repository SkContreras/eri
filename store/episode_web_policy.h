#pragma once
#include "episode_web_media.h"

namespace episode_web {
using media::kHide;
using media::kShow;

// WebView2 executes the scripts below on demand in the top document only.
// Do not install any script or message handler in embedded frames.
inline bool ObservedSite(const std::string&) { return false; }
inline std::string FrameScript() { return {}; }

// Only explicit, visible video server buttons with a single selected option
// can be switched. Numbered options (13..21 in WebServer) are page-local.
// Reading a sample never activates a control or initiates a request.
constexpr char kControls[] = R"JS(((id, sample) => {
  if (window !== window.top || location.protocol !== 'https:') return id ? false : sample;
  const groups = document.querySelectorAll('[data-video-servers], [data-servers], .video-servers');
  if (groups.length !== 1) return id ? false : sample;
  const buttons = groups[0].querySelectorAll('button[type="button"][data-server]');
  if (buttons.length < 2 || buttons.length > 9) return id ? false : sample;
  let mask = 0, selected = 0;
  for (let i = 0; i < buttons.length; i++) {
    const b = buttons[i];
    if (b.form || b.disabled || b.closest('a,form,[hidden],[inert],[aria-hidden="true"],[aria-disabled="true"]') ||
        !b.clientWidth || !b.clientHeight || getComputedStyle(b).visibility !== 'visible') continue;
    const state = b.getAttribute('aria-selected') ?? b.getAttribute('aria-pressed');
    if (state !== 'true' && state !== 'false') continue;
    mask |= 1 << (12 + i);
    if (state === 'true') {
      if (selected) return id ? false : sample;
      selected = 13 + i;
    }
  }
  if (!selected) return id ? false : sample;
  if (id) {
    if (id < 13 || id > 21 || id === selected || !(mask & (1 << (id-1)))) return false;
    buttons[id-13].click();
    return true;
  }
  if (sample[0] === -1) return [7,3,selected,mask];
  return sample.length ? [7,4,selected,mask,...sample] : [7,2,selected,mask];
}))JS";

inline const std::string kSample = std::string(kControls) + "(0," + media::kSample + ");";

inline std::string PickServer(int id) {
  if (id < 13 || id > 21) return "false";
  return std::string(kControls) + "(" + std::to_string(id) + ");";
}
}  // namespace episode_web
