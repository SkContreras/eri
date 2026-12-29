type Connection = EventTarget & { saveData?: boolean };

export function backgroundPlayback(video: HTMLVideoElement | null) {
  if (!video) return;
  const page = video.ownerDocument;
  const browser = page.defaultView;
  if (!browser) return;

  const motion = browser.matchMedia?.('(prefers-reduced-motion: reduce)');
  const network = (browser.navigator as Navigator & { connection?: Connection }).connection;
  let visible = !browser.IntersectionObserver;
  let disposed = false;

  const release = () => {
    if (!video.hasAttribute('src')) return;
    video.pause();
    video.removeAttribute('src');
    video.load();
  };

  const update = () => {
    if (disposed) return;
    if (motion?.matches || network?.saveData) {
      release();
      return;
    }
    if (!visible || page.hidden) {
      if (!video.paused) video.pause();
      return;
    }
    if (!video.hasAttribute('src')) {
      video.src = '/JiruHub/assets/media/jiruhub.mp4';
    }
    // Browsers can reject playback on low power or when a route closes.
    if (video.paused) void video.play().catch(() => {});
  };

  const observer = browser.IntersectionObserver && new browser.IntersectionObserver(entries => {
    visible = entries.at(-1)?.isIntersecting ?? false;
    update();
  });
  observer?.observe(video);
  page.addEventListener('visibilitychange', update);
  motion?.addEventListener?.('change', update);
  network?.addEventListener('change', update);
  update();

  return () => {
    disposed = true;
    observer?.disconnect();
    page.removeEventListener('visibilitychange', update);
    motion?.removeEventListener?.('change', update);
    network?.removeEventListener('change', update);
    release();
  };
}
