// Synchronous, before the first stylesheet. Only validated tokens reach CSS.
(() => {
  const key = 'eri.appearance.v1';
  const root = document.documentElement;
  const defaults = {columns: 6, palette: 'auto', accent: null};
  const accents = {auto: location.pathname.includes('/extensiones') ? '#ffad69' : '#ffa3c2',
    neon: '#b99aff', amber: '#ffae67', neutral: '#c6cee0'};
  function validate(data) {
    return {
      columns: [4,6,8].includes(data?.columns) ? data.columns : 6,
      palette: Object.hasOwn(accents, data?.palette) ? data.palette : 'auto',
      accent: /^#[0-9a-f]{6}$/i.test(data?.accent) ? data.accent : null,
    };
  }
  function read() {
    try { return validate(JSON.parse(localStorage.getItem(key))); }
    catch { return {...defaults}; }
  }
  let current;
  function apply(next, save = false) {
    current = validate(next);
    const {columns,palette,accent} = current;
    root.dataset.palette = palette;
    root.style.setProperty('--columns', columns);
    const hex = accent || accents[palette];
    root.style.setProperty('--chosen', hex);
    // Dark accents retain their hue while interactive text stays legible.
    const [r,g,b] = hex.slice(1).match(/../g).map(channel => parseInt(channel,16));
    const light = .2126*r + .7152*g + .0722*b;
    root.style.setProperty('--lift', Math.max(0, Math.ceil((163-light)/(255-light || 1)*100))+'%');
    if (save) {
      try { localStorage.setItem(key, JSON.stringify(current)); }
      catch { return false; }
    }
    return true;
  }
  apply(read());
  window.eriAppearance = {defaults, accents, apply, get: () => ({...current})};
  addEventListener('storage', e => {
    if (e.key === key || e.key === null) {
      apply(read());
      dispatchEvent(new Event('eri-style'));
    }
  });
})();
