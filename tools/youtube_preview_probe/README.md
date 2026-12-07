# YouTube preview probe

This isolated HTML page is not included in the production application. Serve it from an identified, legitimate application origin compliant with YouTube's embedded player identity requirements. Do not use a fabricated Referer. Open player.html?v=VIDEO_ID with an embeddable official trailer ID. The probe uses the official IFrame API, keeps controls visible, attempts muted autoplay, reports events through the optional SameeriPreview JavaScript bridge, and destroys the player on timeout, error, visibility loss or completion.

Candidate native adapter: webview_all (WebKitGTK 4.1 on Linux, WebView2 on Windows). Do not add it to the main pubspec before validating plugin registration with existing WebViews, Wayland rendering, scrolling/clipping, keyboard focus, audio shutdown, and error 153/client identity. The probe is HTML only; no native Flutter host has yet been implemented or tested.

Acceptance: autoplay when permitted; controls unobstructed; no second player; no sound after exit; fallback to the static Hero for failures. Test on Arch/Hyprland and Windows before production integration.
