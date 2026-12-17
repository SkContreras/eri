const sourceUrl = __ERI_SOURCE_URL__;
const sourceName = __ERI_SOURCE_NAME__;

// A deliberately bounded HTML adapter. It never evaluates a site's scripts or
// guesses API/search/episode endpoints. These helpers also run without DOMParser
// or the browser URL constructor in the embedded extension runtime.
// The optional compatibility rules are packaged only with the desktop app.
const siteRules = null;
const MAX_HTML = 1200000;
const MAX_NODES = 12000;
const MAX_ITEMS = 100;
const MAX_PAGES = 4;
const SEARCH_PAGE_SIZE = 24;
const CACHE_MS = 120000;
const CACHE_UNITS = 1024 * 1024;
const tokenPatterns = new Map();

function decodeEntities(value) {
  const named = {amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ',
    ndash: '–', mdash: '—', hellip: '…', lsquo: '‘', rsquo: '’', ldquo: '“', rdquo: '”'};
  return String(value == null ? '' : value).replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (all, key) => {
    if (key[0] !== '#') return named[key.toLowerCase()] || all;
    const code = key[1].toLowerCase() === 'x' ? parseInt(key.slice(2), 16) : parseInt(key.slice(1), 10);
    if (!code || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) return '';
    return code <= 0xffff ? String.fromCharCode(code) :
      String.fromCharCode(0xd800 + ((code - 0x10000) >> 10), 0xdc00 + ((code - 0x10000) & 1023));
  });
}

function cleanText(value, limit) {
  return decodeEntities(value).replace(/<[^>]*>/g, ' ').replace(/[\u0000-\u001f\u007f]/g, ' ')
    .replace(/\s+/g, ' ').trim().slice(0, limit || 240);
}

function publicHost(host) {
  // The Dart publicSource transport performs DNS and redirect validation too.
  if (!host || host === 'localhost' || /\.(?:localhost|local|internal|test|invalid)$/.test(host)) return false;
  if (host[0] === '[') return false; // Literal IPv6 is deliberately unsupported.
  if (!/^[a-z0-9.-]+$/.test(host) || host.indexOf('.') < 0 || /\.\.|^\.|\.$/.test(host)) return false;
  if (/^[0-9.]+$/.test(host)) {
    const parts = host.split('.').map(Number);
    if (parts.length !== 4 || parts.some(n => !Number.isInteger(n) || n < 0 || n > 255)) return false;
    const a = parts[0], b = parts[1];
    if (a === 0 || a === 10 || a === 127 || a >= 224 || (a === 169 && b === 254) ||
        (a === 172 && b >= 16 && b <= 31) || (a === 192 && (b === 168 || b === 0)) ||
        (a === 100 && b >= 64 && b <= 127) || (a === 198 && (b === 18 || b === 19))) return false;
  }
  return true;
}

function absoluteUrl(value) {
  const raw = decodeEntities(value).trim();
  if (!raw || raw.length > 4096 || /[\s\\\u0000-\u001f\u007f]/.test(raw) || /%(?:0[0-9a-f]|1[0-9a-f]|7f|5c)/i.test(raw)) return null;
  const match = /^(https?):\/\/([^/?#]+)([^?#]*)(\?[^#]*)?(?:#.*)?$/i.exec(raw);
  if (!match || match[2].indexOf('@') !== -1) return null;
  const authority = /^([^:]+)(?::(\d{1,5}))?$/.exec(match[2]);
  if (!authority) return null;
  const scheme = match[1].toLowerCase(), host = authority[1].toLowerCase();
  if (!publicHost(host)) return null;
  const port = authority[2] ? Number(authority[2]) : (scheme === 'https' ? 443 : 80);
  if (port < 1 || port > 65535) return null;
  const suffix = port === (scheme === 'https' ? 443 : 80) ? '' : ':' + port;
  const segments = [];
  const path = match[3] || '/';
  for (const segment of path.split('/')) {
    const dots = segment.replace(/%2e/gi, '.');
    if (dots === '..') segments.pop();
    else if (dots !== '.') segments.push(segment);
  }
  let normalizedPath = segments.join('/');
  if (normalizedPath[0] !== '/') normalizedPath = '/' + normalizedPath;
  if (/(?:\/|\.|%2e)$/i.test(path) && normalizedPath.slice(-1) !== '/') normalizedPath += '/';
  const origin = scheme + '://' + host + suffix;
  return {origin, scheme, host, port, path: normalizedPath || '/', query: match[4] || '',
    url: origin + (normalizedPath || '/') + (match[4] || '')};
}

function resolveUrl(value, base) {
  const raw = decodeEntities(value).trim();
  const parent = absoluteUrl(base);
  if (!parent || !raw || raw[0] === '#' || /[\s\\\u0000-\u001f\u007f]/.test(raw)) return '';
  let joined;
  if (/^[a-z][a-z0-9+.-]*:/i.test(raw)) joined = raw;
  else if (raw.slice(0, 2) === '//') joined = parent.scheme + ':' + raw;
  else if (raw[0] === '/') joined = parent.origin + raw;
  else if (raw[0] === '?') joined = parent.origin + parent.path + raw;
  else joined = parent.origin + parent.path.slice(0, parent.path.lastIndexOf('/') + 1) + raw;
  const parsed = absoluteUrl(joined);
  return parsed ? parsed.url : '';
}

function withoutTracking(url) {
  const parsed = absoluteUrl(url);
  if (!parsed) return '';
  const kept = parsed.query.slice(1).split('&').filter(pair => pair && !/^(?:utm_[^=]*|fbclid|gclid|mc_cid|mc_eid)=/i.test(pair));
  return parsed.origin + parsed.path + (kept.length ? '?' + kept.join('&') : '');
}

function unsafeNavigation(url) {
  const parsed = absoluteUrl(url);
  if (!parsed) return true;
  let path = parsed.path.toLowerCase();
  try { path = decodeURIComponent(path); } catch (_) { return true; }
  return /(?:^|\/)(?:log[ -]?in|log[ -]?out|sign[ -]?in|sign[ -]?out|sign[ -]?up|register|registration|account|admin|wp-admin|wp-login\.php|checkout|cart|payment|subscribe|subscription|unsubscribe|delete|remove|upload|settings|advert(?:s|ising)?|ads?|tracking|track|pixel|redirect|out|click)(?:[/._-]|$)/.test(path) ||
    /[?&](?:redirect(?:_uri)?|return(?:to|_url)?|url|target|goto|continue)=/i.test(parsed.query) ||
    /[?&](?:action|do)=(?:delete|remove|logout|signout|buy|pay|subscribe)(?:&|$)/i.test(parsed.query);
}

function sameNavigationOrigin(from, to) {
  if (!from || !to) return false;
  return from.origin === to.origin || (from.scheme === 'http' && from.port === 80 &&
    to.scheme === 'https' && to.port === 443 && from.host === to.host);
}

function navigationUrl(value, base) {
  const url = resolveUrl(value, base), parsed = absoluteUrl(url), home = absoluteUrl(sourceUrl);
  const parent = absoluteUrl(base);
  // A source may redirect HTTP:80 to HTTPS:443. Permit that same-host upgrade,
  // while never following an observed secure page back to HTTP.
  return sameNavigationOrigin(home, parsed) && sameNavigationOrigin(parent, parsed) &&
    !unsafeNavigation(url) ? withoutTracking(url) : '';
}

function mediaType(url, mime) {
  if (!absoluteUrl(url)) return '';
  const type = String(mime || '').toLowerCase();
  if (/\.m3u8(?:\?|$)/i.test(url) || /(?:application|audio)\/(?:x-)?(?:vnd\.apple\.)?mpegurl/.test(type)) return 'hls';
  if (/\.mp4(?:\?|$)/i.test(url) || type === 'video/mp4') return 'mp4';
  return '';
}

function attributes(token) {
  const result = Object.create(null);
  const body = token.replace(/^<\/?[\w:-]+/, '').replace(/\/?\s*>$/, '');
  const pattern = /([^\s"'<>\/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
  let match;
  while ((match = pattern.exec(body))) {
    const key = match[1].toLowerCase();
    if (!(key in result)) result[key] = decodeEntities(match[2] == null ? (match[3] == null ? (match[4] || '') : match[3]) : match[2]);
  }
  return result;
}

function parseHtml(html, url) {
  if (typeof html !== 'string' || html.length > MAX_HTML || !/<[a-z][\s\S]*>/i.test(html)) {
    throw Error('ERI_UNSUPPORTED_PAGE: This source did not return a supported public HTML page.');
  }
  const root = {tag: 'root', attrs: {}, parent: null, children: []};
  const nodes = [], stack = [root];
  // An unbalanced quote in a header must not swallow the following cards.
  const pattern = /<!--[\s\S]*?-->|<![^>]*>|<\/?([a-z][\w:-]*)\b(?:"[^"<]*"|'[^'<]*'|[^'"<>])*>/gi;
  const lower = html.toLowerCase();
  const voidTags = /^(?:area|base|br|col|embed|hr|img|input|link|meta|param|source|track|wbr)$/;
  let match, offset = 0;
  while ((match = pattern.exec(html))) {
    if (nodes.length >= MAX_NODES) throw Error('ERI_UNSUPPORTED_PAGE: This public page is too complex for the generic adapter.');
    if (match.index > offset) stack[stack.length - 1].children.push(html.slice(offset, match.index));
    offset = pattern.lastIndex;
    if (!match[1]) continue;
    const tag = match[1].toLowerCase();
    if (match[0][1] === '/') {
      for (let i = stack.length - 1; i > 0; i--) {
        if (stack[i].tag === tag) { stack.length = i; break; }
      }
      continue;
    }
    // Handle common omitted closing tags without treating a whole list as one card.
    if (/^(?:li|p|a)$/.test(tag) && stack[stack.length - 1].tag === tag) stack.pop();
    const node = {tag, attrs: attributes(match[0]), parent: stack[stack.length - 1], children: []};
    node.parent.children.push(node);
    nodes.push(node);
    if (/^(?:script|style|textarea)$/.test(tag)) {
      const end = lower.indexOf('</' + tag, offset);
      node.raw = html.slice(offset, end < 0 ? html.length : end);
      const close = end < 0 ? -1 : html.indexOf('>', end);
      offset = close < 0 ? html.length : close + 1;
      pattern.lastIndex = offset;
    } else if (!voidTags.test(tag) && !/\/\s*>$/.test(match[0])) {
      if (stack.length >= 60) throw Error('ERI_UNSUPPORTED_PAGE: This public page is too deeply nested for the generic adapter.');
      stack.push(node);
    }
  }
  if (offset < html.length) stack[stack.length - 1].children.push(html.slice(offset));
  // Streamed HTML stores finished sections in hidden containers until React
  // attaches them to a placeholder. Match the literal pair, never run the script.
  const slots = new Set(nodes.filter(n => n.tag === 'template').map(n => n.attrs.id));
  const sections = new Set();
  for (const node of nodes) {
    if (node.tag !== 'script' || 'src' in node.attrs || !node.raw) continue;
    const pairs = /(?:^|;)\s*\$R(?:C\("(B:[\da-f]+)","(S:[\da-f]+)"\)|S\("(S:[\da-f]+)","(P:[\da-f]+)"\))/gi;
    let pair;
    while ((pair = pairs.exec(node.raw))) {
      if (slots.has(pair[1] || pair[4])) sections.add(pair[2] || pair[3]);
    }
  }
  for (const node of nodes) {
    if (node.tag === 'div' && sections.has(node.attrs.id)) delete node.attrs.hidden;
  }
  const doc = {url, base: url, nodes, root, structured: []};
  const base = nodes.find(n => n.tag === 'base' && n.attrs.href);
  if (base) doc.base = navigationUrl(base.attrs.href, url) || url;
  let structuredCount = 0;
  function collect(value, depth) {
    if (!value || typeof value !== 'object' || depth > 12 || structuredCount >= 800) return;
    structuredCount++;
    if (Array.isArray(value)) { for (const child of value.slice(0, 200)) collect(child, depth + 1); return; }
    doc.structured.push(value);
    for (const key of Object.keys(value).slice(0, 60)) collect(value[key], depth + 1);
  }
  for (const script of nodes.filter(n => n.tag === 'script' && /^application\/ld\+json(?:\s*;|$)/i.test(n.attrs.type || '')).slice(0, 12)) {
    if (!script.raw || script.raw.length > 300000 || excluded(script.parent, true)) continue;
    try { collect(JSON.parse(script.raw.trim()), 0); } catch (_) { /* Malformed metadata is not executable content. */ }
  }
  const title = textOf(nodes.find(n => n.tag === 'title'));
  if (/^(?:just a moment|checking your browser|access denied|attention required|verify (?:you are|you're) human|security check|robot check)/i.test(title) ||
      nodes.some(n => n.tag === 'form' && /^(?:challenge-form|challenge-running|captcha-form)$/i.test(n.attrs.id || ''))) {
    throw Error('ERI_ACCESS_BLOCKED: This site requires a browser challenge or sign-in. A public HTML catalogue is required.');
  }
  return doc;
}

function descendants(node, predicate, limit) {
  if (!node) return [];
  const result = [], pending = [node];
  let visited = 0;
  while (pending.length && visited++ < (limit || 500)) {
    const current = pending.pop();
    if (typeof current === 'string') continue;
    if (predicate(current)) result.push(current);
    for (let i = current.children.length - 1; i >= 0; i--) pending.push(current.children[i]);
  }
  return result;
}

function textOf(node, limit) {
  if (!node) return '';
  const pending = [node], parts = [];
  let visited = 0, length = 0;
  while (pending.length && visited++ < 800 && length < (limit || 1000)) {
    const current = pending.pop();
    if (typeof current === 'string') { parts.push(current.slice(0, (limit || 1000) - length)); length += current.length; continue; }
    if (/^(?:script|style|noscript|template)$/.test(current.tag)) continue;
    for (let i = current.children.length - 1; i >= 0; i--) pending.push(current.children[i]);
  }
  return cleanText(parts.join(' '), limit || 1000);
}

function marker(node) { return ((node.attrs.id || '') + ' ' + (node.attrs.class || '')).toLowerCase(); }
function tokenMatch(value, words) {
  // All word lists are fixed by this adapter. No page text becomes a pattern.
  let expression = tokenPatterns.get(words);
  if (!expression) {
    expression = new RegExp('(?:^|[\\s_-])(?:' + words + ')(?:$|[\\s_-])', 'i');
    if (tokenPatterns.size < 32) tokenPatterns.set(words, expression);
  }
  return expression.test(value);
}

function excluded(node, navigation) {
  if (!node) return false;
  const key = navigation ? 'navExcluded' : 'contentExcluded';
  if (node[key] === undefined) node[key] = isExcluded(node, navigation);
  return node[key];
}

function isExcluded(node, navigation) {
  for (let current = node; current && current.tag !== 'root'; current = current.parent) {
    const attrs = current.attrs;
    if ('hidden' in attrs || attrs['aria-hidden'] === 'true' || /display\s*:\s*none|visibility\s*:\s*hidden/i.test(attrs.style || '')) return true;
    if (/^(?:script|style|noscript|template)$/.test(current.tag)) return true;
    if (tokenMatch(marker(current), 'ad|ads|advert|advertisement|advertising|sponsored|tracker|tracking|cookie|consent|social|share|modal')) return true;
    let globalHeader = current.tag === 'header';
    if (globalHeader) {
      for (let parent = current.parent; parent; parent = parent.parent) {
        if (parent.tag === 'article') { globalHeader = false; break; }
      }
    }
    if (!navigation && (globalHeader || /^(?:nav|footer|aside|form)$/.test(current.tag) ||
        /^(?:navigation|banner|complementary)$/.test(attrs.role || '') ||
        tokenMatch(marker(current), 'menu|navbar|breadcrumb|breadcrumbs|pagination|pager|toolbar|seo-text'))) return true;
  }
  return false;
}

function meaningfulTitle(value) {
  const title = cleanText(value);
  if (/^(?:\{[^{}]*\}|loading[.…]*|cargando[.…]*|ver (?:ahora|más|todo|anime)|inicio|imagen|img)$/i.test(title)) return '';
  if (!title || /^(?:home|homepage|menu|next|previous|prev|more|read more|learn more|watch(?: now)?|play|download|search|sign in|log in|register|contact|about|privacy(?: policy)?|terms(?: of service)?|all (?:videos|series|episodes)|[›»←→‹«]+)$/i.test(title)) return '';
  return title;
}

function utilityUrl(url) {
  const parsed = absoluteUrl(url);
  return !parsed || (parsed.path === '/' && !parsed.query) ||
    /\.(?:css|js|json|xml|png|jpe?g|gif|webp|svg|ico|pdf|zip)(?:$)/i.test(parsed.path) ||
    /^\/(?:about|contact|help|faq|privacy|terms|feed|rss|search|categories|category|tags?|genres?|generos?|studios?|people|characters?|temporada|season|perfil|community|comments?)(?:\/|$)/i.test(parsed.path) ||
    /^\/(?:anime|animes|catalog|catalogo|directorio|tv|series)\/?$/i.test(parsed.path) ||
    /^\/(?:home|index\.(?:html?|php))\/?$/i.test(parsed.path);
}

function schemaType(value, wanted) {
  const list = Array.isArray(value && value['@type']) ? value['@type'] : [value && value['@type']];
  return list.some(type => wanted.indexOf(String(type || '').split(/[\/#]/).pop().toLowerCase()) !== -1);
}

function valueUrl(value) {
  if (Array.isArray(value)) return valueUrl(value[0]);
  if (value && typeof value === 'object') return valueUrl(value.url || value.contentUrl || value['@id']);
  return typeof value === 'string' ? value : '';
}

function coverUrl(value, doc) { return resolveUrl(valueUrl(value), doc.base); }

function nodeCover(node, doc) {
  const image = descendants(node, n => n.tag === 'img')[0];
  if (!image) return '';
  for (const key of ['data-src', 'data-lazy-src', 'data-original', 'src']) {
    const url = coverUrl(image.attrs[key], doc);
    if (url && !/(?:transparent|spacer|pixel|blank)(?:[._/-]|\?|$)/i.test(url)) return url;
  }
  const candidates = (image.attrs['data-srcset'] || image.attrs.srcset || '').split(',');
  for (let i = candidates.length - 1; i >= 0; i--) {
    const url = coverUrl(candidates[i].trim().split(/\s+/)[0], doc);
    if (url) return url;
  }
  return '';
}

function cardContainer(anchor) {
  for (let node = anchor, depth = 0; node && depth < 6; node = node.parent, depth++) {
    if (node.tag === 'article' || /(?:^|\s)crd(?:\s|$)/.test(marker(node)) ||
        tokenMatch(marker(node), 'card|tile|post|entry|result|video|series|movie|episode|item')) return node;
    if (/^(?:body|main|nav|header|footer)$/.test(node.tag)) break;
  }
  return anchor;
}

function nodeTitle(anchor, container) {
  const heading = descendants(container, n => /^h[1-6]$/.test(n.tag) || n.attrs.itemprop === 'name' || tokenMatch(marker(n), 'title|titulo|span-slider'))[0];
  const image = descendants(anchor, n => n.tag === 'img')[0];
  const strong = image && descendants(anchor, n => n.tag === 'strong')[0];
  return meaningfulTitle(textOf(heading)) || meaningfulTitle(anchor.attrs.title) ||
    meaningfulTitle(textOf(strong)) || meaningfulTitle(image && image.attrs.alt) ||
    meaningfulTitle(textOf(anchor, 240));
}

function metadata(doc) {
  if (doc.info) return doc.info;
  function meta(names) {
    const node = doc.nodes.find(n => n.tag === 'meta' && names.indexOf((n.attrs.property || n.attrs.name || '').toLowerCase()) !== -1);
    return node ? node.attrs.content || '' : '';
  }
  const item = doc.structured.find(n => schemaType(n, ['tvseries', 'creativeworkseries', 'movie', 'videoobject', 'tvepisode', 'episode', 'article', 'blogposting', 'newsarticle'])) || {};
  const heading = doc.nodes.find(n => n.tag === 'h1' && !excluded(n) && /(?:^|\s)title(?:$|\s)/i.test(n.attrs.class || '')) ||
    doc.nodes.find(n => n.tag === 'h1' && !excluded(n)) ||
    doc.nodes.find(n => n.tag === 'h2' && tokenMatch(marker(n), 'film-name') && !excluded(n));
  const video = doc.nodes.find(n => n.tag === 'video' && !excluded(n));
  const summary = doc.nodes.find(n => !excluded(n) && (n.attrs.itemprop === 'description' ||
    tokenMatch(marker(n), 'synopsis|description|summary|overview')));
  const poster = doc.nodes.find(n => n.tag === 'img' && !excluded(n) &&
    (n.attrs.itemprop === 'image' || tokenMatch(marker(n) + ' ' + (n.parent ? marker(n.parent) : ''), 'poster|cover')));
  const title = meaningfulTitle(textOf(heading)) || meaningfulTitle(item.name || item.headline) ||
    meaningfulTitle(meta(['og:title', 'twitter:title'])) || meaningfulTitle(textOf(doc.nodes.find(n => n.tag === 'title')));
  const description = cleanText(item.description || meta(['description', 'og:description', 'twitter:description']) || textOf(summary, 1600), 1600);
  const cover = coverUrl(item.image || item.thumbnailUrl, doc) || coverUrl(meta(['og:image', 'twitter:image']), doc) ||
    coverUrl(video && video.attrs.poster, doc) || nodeCover(poster, doc);
  return doc.info = {title, cover, desc: description};
}

function player(doc) {
  if (doc.playback) return doc.playback;
  const media = [];
  let verified = false;
  function add(raw, mime) {
    const url = resolveUrl(valueUrl(raw), doc.base), type = mediaType(url, mime);
    if (type && !unsafeNavigation(url) && !media.some(row => row.url === url)) { media.push({type, url}); verified = true; }
  }
  for (const node of doc.nodes) {
    if (node.tag !== 'video' && node.tag !== 'iframe') continue;
    if (excluded(node) || tokenMatch(marker(node), 'background|decorative|hero')) continue;
    if (node.tag === 'video') {
      if ('autoplay' in node.attrs && 'loop' in node.attrs && !('controls' in node.attrs)) continue;
      if ('controls' in node.attrs || node.attrs.src) verified = true;
      add(node.attrs.src, node.attrs.type);
      for (const source of descendants(node, n => n.tag === 'source')) add(source.attrs.src, source.attrs.type);
    }
    if (node.tag === 'iframe') {
      const url = resolveUrl(node.attrs.src || node.attrs['data-src'], doc.base);
      if (!url || unsafeNavigation(url) || /(?:captcha|challenge|recaptcha|maps|widget|advert|doubleclick)/i.test(url)) continue;
      if (/(?:[/.?_-])(?:embed|player|video|watch)(?:[/.?=_-]|$)/i.test(url) ||
          /\b(?:video|player|episode)\b/i.test(node.attrs.title || '') ||
          tokenMatch(marker(node), 'video|player') || 'allowfullscreen' in node.attrs) verified = true;
    }
  }
  for (const item of doc.structured) {
    if (!schemaType(item, ['videoobject'])) continue;
    add(item.contentUrl, item.encodingFormat);
    const embed = resolveUrl(valueUrl(item.embedUrl), doc.base);
    if (embed && !unsafeNavigation(embed) && !/(?:captcha|challenge|advert|doubleclick)/i.test(embed)) verified = true;
  }
  return {media, verified: verified || !!siteRules?.player(doc)};
}

// Homepages often mix a directory with a feed of recent *episodes*. Keep
// both kinds separate so the feed cannot exhaust the limit before the series.
function episodeRoute(path) {
  return /^\/(?:watch|ver|play|episodes?)\//i.test(path) ||
    /\/(?:capitulo|episodio)\/|[-/](?:episode|episodio|capitulo|ep)-\d+(?:[-./]|$)/i.test(path) ||
    /^\/media\/[^/]+\/\d+(?:\.\d+)?\/?$/i.test(path);
}

// Each reader only contributes data through the same title, URL, origin and
// deduplication checks. A page may mix structured and visual cards.
function structuredCards(doc, add) {
  for (const list of doc.structured) {
    if (!schemaType(list, ['itemlist'])) continue;
    const elements = Array.isArray(list.itemListElement) ? list.itemListElement : [];
    for (const entry of elements.slice(0, MAX_ITEMS)) {
      if (!entry || typeof entry !== 'object') continue;
      const item = entry.item && typeof entry.item === 'object' ? entry.item : entry;
      add(item.name || item.headline || entry.name, valueUrl(item.url || item['@id'] || entry.item || entry.url),
        coverUrl(item.image || item.thumbnailUrl || entry.image, doc));
    }
  }
}

function htmlCards(doc, add) {
  let visited = 0;
  for (const anchor of doc.nodes) {
    if (anchor.tag !== 'a' || !anchor.attrs.href || excluded(anchor) || visited++ >= 1600) continue;
    const container = cardContainer(anchor);
    const image = descendants(anchor, n => n.tag === 'img')[0];
    const info = /\/info\/?\?/i.test(anchor.attrs.href) && querySeries(navigationUrl(anchor.attrs.href, doc.base));
    if (container === anchor && !image && !(info && descendants(anchor, n => /^h[1-4]$/.test(n.tag)).length) &&
        !tokenMatch(marker(anchor), 'card|tile|post|entry|result|video|series|movie|item')) continue;
    const numberedLink = /\/\d+\/?$/.test(anchor.attrs.href) &&
      /^(?:ep\.?|episode|episodio|cap[ií]tulo)\s*\d+|\s-\s*\d+$/i.test(textOf(anchor, 240));
    add(nodeTitle(anchor, container), anchor.attrs.href, nodeCover(container, doc), numberedLink);
  }
}

// HTML microdata can describe a whole catalogue without a single <a> tag.
// Only accept explicit item identities, never arbitrary data attributes.
function microdataCards(doc, add) {
  let visited = 0;
  for (const node of doc.nodes) {
    if (!('itemscope' in node.attrs) || excluded(node) ||
        !/(?:^|\/)(?:TVSeries|CreativeWorkSeries|Movie|VideoObject)$/i.test(node.attrs.itemtype || '')) continue;
    if (++visited > MAX_ITEMS) break;
    const fields = descendants(node, child => !!child.attrs.itemprop, 80);
    const value = name => {
      const field = fields.find(n => n.attrs.itemprop === name);
      return field && (field.attrs.content || field.attrs.href || field.attrs.src || textOf(field, 240));
    };
    add(value('name') || value('headline'), value('url') || node.attrs.itemid,
      coverUrl(value('image') || value('thumbnailUrl'), doc));
  }
}

function catalogue(doc) {
  if (doc.items) return doc.items;
  const pairedEpisodes = new Set(doc.watchLinks.map(link => link.url));
  const rows = [], releases = [], byUrl = Object.create(null);
  function add(title, rawUrl, cover, release = false) {
    title = meaningfulTitle(title);
    let url = navigationUrl(rawUrl, doc.base);
    if (siteRules && url) {
      const card = siteRules.card(url, title);
      if (!card) return;
      ({url, title} = card);
    }
    if (!title || !url || url === withoutTracking(doc.url) || utilityUrl(url) || pairedEpisodes.has(url)) return;
    if (byUrl[url]) { if (!byUrl[url].cover && cover) byUrl[url].cover = cover; return; }
    const target = (release || episodeRoute(absoluteUrl(url).path)) ? releases : rows;
    if (target.length >= MAX_ITEMS) return;
    const row = {title, url, cover: cover || ''};
    byUrl[url] = row;
    target.push(row);
  }
  if (doc.structured.length) structuredCards(doc, add);
  if (doc.nodes.some(n => 'itemscope' in n.attrs)) microdataCards(doc, add);
  htmlCards(doc, add);
  // Prefer titles with an explicit episode over upcoming or client-only entries.
  if (doc.watchLinks.length) {
    const linked = new Set(doc.watchLinks.map(row => row.series));
    rows.sort((a, b) => Number(linked.has(b.url)) - Number(linked.has(a.url)));
  }
  const playback = player(doc), info = metadata(doc);
  if (playback.verified && info.title && rows.length < MAX_ITEMS) {
    rows.unshift({title: info.title, url: doc.url, cover: info.cover, episodeCount: 1});
  }
  return rows.length ? rows : releases;
}

// Only use an explicitly linked directory when a landing page has no cards.
// A single hop, never a guessed path or a recursive walk through a site's menu.
function directoryLink(doc) {
  for (const link of doc.nodes) {
    if (link.tag !== 'a' || !link.attrs.href || excluded(link, true)) continue;
    if (!/^(?:directorio|cat[aá]logo|anime list|directory)(?: de animes?)?$/i.test(textOf(link, 60))) continue;
    const url = navigationUrl(link.attrs.href, doc.base);
    if (url && url !== withoutTracking(doc.url) && !mediaType(url)) return url;
  }
  return '';
}

function nextPage(doc) {
  if (doc.next !== undefined) return doc.next;
  for (const node of doc.nodes) {
    if (!/^(?:a|link)$/.test(node.tag) || !node.attrs.href || excluded(node, true)) continue;
    const rel = String(node.attrs.rel || '').toLowerCase().split(/\s+/);
    const label = textOf(node, 80).toLowerCase();
    if (rel.indexOf('next') === -1 && !(node.tag === 'a' &&
        (/^(?:next(?: page)?|older(?: posts)?|siguiente(?: página)?|próxima(?: página)?|ver más animes|[›»→])$/i.test(label) || tokenMatch(marker(node), 'next')))) continue;
    const url = navigationUrl(node.attrs.href, doc.base);
    if (url && url !== withoutTracking(doc.url) && !mediaType(url)) return url;
  }
  return '';
}

function searchSpec(doc) {
  if (doc.search !== undefined) return doc.search;
  for (const form of doc.nodes) {
    if (form.tag !== 'form' || excluded(form, true) || (form.attrs.method || 'get').toLowerCase() !== 'get') continue;
    const inputs = descendants(form, n => n.tag === 'input');
    if (inputs.some(n => /^(?:password|file)$/i.test(n.attrs.type || ''))) continue;
    const input = inputs.find(n => n.attrs.name && (n.attrs.type === 'search' || /^(?:q|s|query|search|keyword|term)$/i.test(n.attrs.name)));
    const action = navigationUrl(form.attrs.action || doc.url, doc.base);
    if (!input || !action) continue;
    const hidden = inputs.filter(n => n.attrs.type === 'hidden' && n.attrs.name &&
      !/(?:token|csrf|auth|session|password)/i.test(n.attrs.name) && n.attrs.name !== input.attrs.name).slice(0, 12)
      .map(n => [n.attrs.name.slice(0, 80), (n.attrs.value || '').slice(0, 256)]);
    return {action, name: input.attrs.name.slice(0, 80), hidden};
  }
  for (const item of doc.structured) {
    if (!schemaType(item, ['searchaction'])) continue;
    const target = typeof item.target === 'string' ? item.target : item.target && item.target.urlTemplate;
    if (typeof target !== 'string' || !/\{(?:search_term_string|query)\}/.test(target)) continue;
    const probe = target.replace(/\{(?:search_term_string|query)\}/g, 'eri');
    if (navigationUrl(probe, doc.base)) return {template: target, base: doc.base};
  }
  for (const link of doc.nodes) {
    if (!/^(?:a|link)$/.test(link.tag) || !/\bsearch\b/i.test(link.attrs.rel || '') || excluded(link, true)) continue;
    const action = navigationUrl(link.attrs.href, doc.base), parsed = absoluteUrl(action);
    const parameter = parsed && /(?:^|&)((?:q|s|query|search|keyword|term))=/i.exec(parsed.query.slice(1));
    if (parameter) return {action, name: parameter[1], hidden: []};
  }
  return null;
}

function searchUrl(spec, query) {
  if (spec.template) return navigationUrl(spec.template.replace(/\{(?:search_term_string|query)\}/g, encodeURIComponent(query)), spec.base);
  const parsed = absoluteUrl(spec.action), names = [spec.name].concat(spec.hidden.map(pair => pair[0]));
  const pairs = parsed.query.slice(1).split('&').filter(pair => {
    if (!pair) return false;
    let name;
    try { name = decodeURIComponent(pair.split('=')[0].replace(/\+/g, ' ')); } catch (_) { return false; }
    return names.indexOf(name) === -1;
  });
  for (const pair of spec.hidden.concat([[spec.name, query]])) pairs.push(encodeURIComponent(pair[0]) + '=' + encodeURIComponent(pair[1]));
  return navigationUrl(parsed.origin + parsed.path + '?' + pairs.join('&'), spec.action);
}

// Some series pages publish JSON tuples [number, relative episode slug, ...]
// beside the show's identity. Accept only literal data for this exact series.
function inlineEpisodes(doc) {
  const current = absoluteUrl(doc.url);
  const route = /^\/(?:anime|serie|series)\/(\d+)\/([a-z0-9_-]+)\/?$/i.exec(current.path);
  if (!route || !doc.nodes.some(n => /^(?:episodeList|episodes-list|listcaps)$/i.test(n.attrs.id || ''))) return [];
  for (const script of doc.nodes) {
    if (script.tag !== 'script' || !script.raw || script.raw.length > 300000 || excluded(script.parent, true)) continue;
    const identity = /\b(?:var|let|const)\s+anime_info\s*=\s*(\[[^\]]*\])\s*;/.exec(script.raw);
    const literal = identity && /\b(?:var|let|const)\s+episodes\s*=\s*(\[[\s\S]*?\])\s*(?:;|$)/.exec(script.raw);
    if (!literal) continue;
    let info, entries;
    try {
      info = JSON.parse(identity[1]);
      // A trailing comma after the final tuple is legal in JS, not in JSON.
      entries = JSON.parse(literal[1].replace(/\],\s*\]$/, ']]'));
    } catch (_) { continue; }
    if (!Array.isArray(info) || String(info[0]) !== route[1] || info[2] !== route[2] || !Array.isArray(entries)) continue;
    const rows = new Map();
    for (const entry of entries.slice(0, 300)) {
      if (!Array.isArray(entry) || typeof entry[1] !== 'string') continue;
      const slug = /^(?:episodio|episode|capitulo)-([1-9]\d{0,5})$/i.exec(entry[1]);
      if (!slug || String(entry[0]) !== slug[1]) continue;
      const number = Number(slug[1]);
      const url = navigationUrl(entry[1], current.origin + current.path.replace(/\/?$/, '/'));
      if (url) rows.set(number, {name: 'Episodio ' + number, episodeNumber: number, url});
    }
    return [...rows.values()].sort((a, b) => a.episodeNumber - b.episodeNumber);
  }
  return [];
}

function episodeLinks(doc) {
  if (doc.episodes) return doc.episodes.slice();
  const rows = [], seen = Object.create(null);
  const series = querySeries(doc.url);
  const current = absoluteUrl(doc.url).path.replace(/\/$/, '');
  function add(rawUrl, rawName, cover, number) {
    const resolved = resolveUrl(rawUrl, doc.base);
    const url = mediaType(resolved) ? resolved : navigationUrl(rawUrl, doc.base);
    const name = meaningfulTitle(rawName);
    if (!url || !name || unsafeNavigation(url) || utilityUrl(url) || url === withoutTracking(doc.url)) return;
    if (seen[url]) {
      if (number && !seen[url].episodeNumber) Object.assign(seen[url], {episodeNumber: number, name});
      return;
    }
    if (rows.length >= 300) return;
    const row = {name, url};
    seen[url] = row;
    if (number) row.episodeNumber = number;
    if (cover) row.thumbnail = cover;
    rows.push(row);
  }
  for (const item of doc.structured) {
    if (schemaType(item, ['episode', 'tvepisode'])) add(valueUrl(item.url || item['@id']), item.name || item.headline, coverUrl(item.image || item.thumbnailUrl, doc));
    if (schemaType(item, ['tvseries', 'creativeworkseries', 'tvseason'])) {
      const episodes = Array.isArray(item.episode) ? item.episode : (item.episode ? [item.episode] : []);
      for (const entry of episodes.slice(0, 300)) if (entry && typeof entry === 'object') add(valueUrl(entry.url || entry['@id']), entry.name, coverUrl(entry.image, doc));
    }
  }
  for (const anchor of doc.nodes) {
    if (anchor.tag !== 'a' || !anchor.attrs.href || excluded(anchor) || anchor.attrs['aria-disabled'] === 'true') continue;
    const image = descendants(anchor, n => n.tag === 'img')[0];
    const text = textOf(anchor, 240) || anchor.attrs.title || (image && image.attrs.alt) || '';
    let context = '';
    for (let node = anchor, depth = 0; node && depth < 6; node = node.parent, depth++) context += ' ' + marker(node);
    if (tokenMatch(context, 'related|relacionados|recommendations?|recommended|recommend|suggestions?|comments?|comunidad')) continue;
    const resolved = resolveUrl(anchor.attrs.href, doc.base);
    const target = absoluteUrl(resolved);
    if (!target) continue;
    if (series && /\/watch\/?$/i.test(target.path)) {
      const watch = queryEpisode(resolved);
      if (watch?.series === doc.url) {
        add(watch.url, 'Episodio ' + watch.number, nodeCover(anchor, doc), watch.number);
      }
      continue;
    }
    const attrs = anchor.parent.attrs;
    const declared = anchor.attrs['data-episode-number'] || anchor.attrs['data-episodio-numero'] ||
      attrs['data-episode-number'] || attrs['data-episodio-numero'];
    const child = /^\/(?:media|anime|series|tv)\/[^/]+$/i.test(current) &&
      target.path.startsWith(current + '/') && target.path.slice(current.length + 1).match(/^([1-9]\d{0,5})\/?$/);
    const number = /^[1-9]\d{0,5}$/.test(declared) ? Number(declared) : child && Number(child[1]);
    const list = tokenMatch(context, 'episode|episodes|episodeList|chapter|chapters|playlist|episodio|episodios|capitulo|capitulos|listcaps');
    // A generic /watch/ button in a recommendations grid is not an episode.
    const label = /\b(?:episode|episodio|cap[ií]tulo|chapter|part)\s*\d|\bep[.\s_-]*\d|\bs\d+e\d+\b/i.test(text);
    const episodePath = /\/episodes?\/|\/(?:play|watch)\/\d+\/?$/i.test(target.path);
    if (!number && !mediaType(resolved) && !list && !episodePath) {
      if (!label || /^\/(?:media|anime|tv)\/[^/]+\/?$/i.test(target.path)) continue;
    }
    add(anchor.attrs.href, number ? 'Episodio ' + number : text, nodeCover(anchor, doc), number);
  }
  if (!rows.length) return inlineEpisodes(doc);
  if (rows.every(row => row.episodeNumber)) rows.sort((a, b) => a.episodeNumber - b.episodeNumber);
  return rows;
}

// A page may publish separate detail and watch links for one ID. Keep the
// exact advertised episode URL, including its language and source selector.
function querySeries(url) {
  const parsed = absoluteUrl(url);
  return parsed && /\/info\/?$/i.test(parsed.path) &&
    /^\?id=[1-9]\d{0,11}(?:&src=[\w-]{1,32})?$/.test(parsed.query);
}

function queryEpisode(url) {
  const parsed = absoluteUrl(url);
  if (!parsed || !/\/watch\/?$/i.test(parsed.path)) return null;
  const match = /^(\?id=[1-9]\d{0,11}(?:&src=[\w-]{1,32})?)&ep=([1-9]\d{0,5})(?:&(?:lang|svr)=[\w-]{1,32})*$/.exec(parsed.query);
  if (!match) return null;
  const series = parsed.origin + parsed.path.replace(/\/watch\/?$/i, '/info') + match[1];
  return {series, url, number: Number(match[2])};
}

function publishedWatchLinks(doc) {
  const links = [], details = new Set();
  for (const node of doc.nodes) {
    if (node.tag !== 'a' || !/\/(?:watch|info)\/?\?/i.test(node.attrs.href || '') ||
        excluded(node) || node.attrs['aria-disabled'] === 'true') continue;
    const url = navigationUrl(node.attrs.href, doc.base);
    if (querySeries(url)) details.add(url);
    const watch = queryEpisode(url);
    if (watch && links.length < 300) links.push(watch);
  }
  return links.filter(link => details.has(link.series));
}

// Numeric arrays alone are ambiguous. Require this page's own series slug,
// an episode list, and a consistent route demonstrated by the public listing.
function numberedList(doc) {
  const route = /^\/(?:anime|media|show|serie|series)\/([a-z0-9][a-z0-9_-]{0,159})\/?$/i.exec(absoluteUrl(doc.url).path);
  if (!route || !doc.nodes.some(n => /^(?:ul|ol|div)$/.test(n.tag) && !excluded(n, true) &&
      tokenMatch(marker(n), 'episodelist|episodes-list|episode-list'))) return null;
  for (const script of doc.nodes) {
    if (script.tag !== 'script' || 'src' in script.attrs || !script.raw ||
        script.raw.length > 300000 || excluded(script.parent, true)) continue;
    const info = /\b(?:var|let|const)\s+anime_info\s*=\s*(\[[^\]]*\])\s*;/.exec(script.raw);
    const list = info && /\b(?:var|let|const)\s+episodes\s*=\s*(\[[\d,\s]+\])\s*(?:;|$)/.exec(script.raw);
    if (!list) continue;
    try {
      const identity = JSON.parse(info[1]), numbers = JSON.parse(list[1]);
      if (identity[1] !== route[1] || !numbers.length ||
          !numbers.every(n => Number.isInteger(n) && n > 0 && n <= 999999)) continue;
      return {slug: route[1], numbers: [...new Set(numbers)].sort((a, b) => a - b).slice(0, 300)};
    } catch (_) { /* Only literal JSON is supported. */ }
  }
  return null;
}

function episodePrefix(rows) {
  const links = new Set();
  let prefix;
  for (const row of rows) {
    const target = absoluteUrl(row.url);
    if (!target || target.query) continue;
    const route = /^(\/(?:ver|watch|play|episode)\/)[\w-]+-([1-9]\d{0,5})$/i.exec(target.path);
    if (!route) continue;
    const label = /(?:^|\s)(\d+)$/.exec(row.name);
    if (!label || label[1] !== route[2] || (prefix && prefix !== route[1])) return null;
    links.add(target.path);
    prefix = route[1];
  }
  return links.size >= 2 ? prefix : null;
}

// Acyclic, data-only projection. DOM nodes, script bodies, parent pointers
// and the original response do not survive in the cache.
function summarizePage(raw, url) {
  const doc = parseHtml(raw, url);
  doc.playback = player(doc);
  doc.watchLinks = publishedWatchLinks(doc);
  return {url, base: doc.base, playback: doc.playback, info: metadata(doc),
    watchLinks: doc.watchLinks, numbered: numberedList(doc),
    items: catalogue(doc), search: searchSpec(doc), next: nextPage(doc), directory: directoryLink(doc),
    ...siteRules?.summary(doc, url),
    episodes: episodeLinks(doc)};
}

export default class extends Extension {
  constructor() {
    super();
    this._cache = new Map();
    this._pending = new Map();
    this._episodePages = new Set();
    this._media = new Map();
  }

  async load() {}
  async createFilter() { return {}; }

  _direct() {
    const url = resolveUrl(sourceUrl, sourceUrl), type = mediaType(url);
    return type ? {type, url} : null;
  }

  async _page(rawUrl) {
    const url = navigationUrl(rawUrl, sourceUrl);
    if (!url || mediaType(url)) throw Error('Only public pages on the source origin can be browsed.');
    const cached = this._cache.get(url);
    if (cached) {
      this._cache.delete(url);
      const age = Date.now() - cached.at;
      if (age >= 0 && age < CACHE_MS) {
        this._cache.set(url, cached);
        return cached.doc;
      }
    }
    if (this._pending.has(url)) return this._pending.get(url);
    const pending = Promise.resolve().then(async () => {
      const raw = await this.request('', {publicSource: true, timeoutMs: 8000,
        headers: {'Miru-Url': url, Accept: 'text/html,application/xhtml+xml', Referer: sourceUrl}});
      if (typeof raw !== 'string' || raw.length > MAX_HTML) throw Error('ERI_UNSUPPORTED_PAGE: Unsupported public HTML page.');
      const packed = raw.length >= 8192 && typeof this.parsePublicPage === 'function'
        ? await this.parsePublicPage(raw, url, sourceUrl)
        : JSON.stringify(summarizePage(raw, url));
      const doc = JSON.parse(packed);
      // A large page is usable even when its projection cannot be retained.
      if (packed.length <= CACHE_UNITS) {
        const now = Date.now();
        let units = packed.length;
        for (const [key, entry] of this._cache) {
          if (now < entry.at || now - entry.at >= CACHE_MS) this._cache.delete(key);
          else units += entry.units;
        }
        while (this._cache.size >= 10 || units > CACHE_UNITS) {
          const oldest = this._cache.keys().next().value;
          units -= this._cache.get(oldest).units;
          this._cache.delete(oldest);
        }
        this._cache.set(url, {at: now, doc, units: packed.length});
      }
      return doc;
    });
    this._pending.set(url, pending);
    try { return await pending; } finally { this._pending.delete(url); }
  }

  _remember(doc) {
    const playback = player(doc);
    for (const media of playback.media) this._rememberMedia(media.url, doc.url);
    return playback;
  }

  _rememberMedia(url, page) {
    this._media.delete(url);
    this._media.set(url, page);
    while (this._media.size > 400) this._media.delete(this._media.keys().next().value);
  }

  _rememberEpisode(url) {
    this._episodePages.add(url);
    while (this._episodePages.size > 1200) this._episodePages.delete(this._episodePages.values().next().value);
  }

  async _cataloguePage(start, number) {
    let url = start;
    const visited = new Set(), seenItems = new Set();
    for (let page = 1; page <= number && page <= MAX_PAGES && url && !visited.has(url); page++) {
      visited.add(url);
      let doc = await this._page(url);
      if (page === 1 && url === sourceUrl && !doc.items.length && doc.directory) {
        visited.add(doc.directory);
        doc = await this._page(doc.directory);
      }
      this._remember(doc);
      const items = catalogue(doc).filter(item => {
        if (seenItems.has(item.url)) return false;
        seenItems.add(item.url);
        return true;
      });
      if (page === number) return items;
      url = nextPage(doc);
    }
    return [];
  }

  async latest(page) {
    const number = Math.max(1, Math.floor(Number(page) || 1));
    if (number > MAX_PAGES) return [];
    const direct = this._direct();
    if (direct) return number === 1 ? [{title: cleanText(sourceName) || 'Video', url: direct.url, cover: '', episodeCount: 1}] : [];
    return this._cataloguePage(sourceUrl, number);
  }

  // Installation only. Do not fan out on every visit to the catalogue.
  async probeCatalog() {
    const items = await this.latest(1);
    if (!items.length) return [];
    let failure;
    for (const item of items.slice(0, 3)) {
      try {
        const detail = await this.detail(item.url);
        if (detail.episodes.some(group => group.urls.length)) return items;
      } catch (error) {
        // Preserve transport failures if none of the other cards validates.
        if (!error?.emptyDetail) failure = failure || error;
      }
    }
    if (failure) throw failure;
    throw Error('ERI_NO_PUBLIC_EPISODES');
  }

  async search(keyword, page) {
    const query = cleanText(keyword, 160), number = Math.max(1, Math.floor(Number(page) || 1));
    if (!query) return this.latest(number);
    if (number > Math.ceil(MAX_ITEMS * MAX_PAGES / SEARCH_PAGE_SIZE)) return [];
    const direct = this._direct();
    if (direct) return number === 1 && cleanText(sourceName).toLowerCase().indexOf(query.toLowerCase()) !== -1 ? this.latest(1) : [];
    const home = await this._page(sourceUrl), spec = searchSpec(home);
    if (spec) return number > MAX_PAGES ? [] : this._cataloguePage(searchUrl(spec, query), number);
    const words = query.toLowerCase().split(/\s+/), results = [], visited = new Set(), seen = new Set();
    let url = !home.items.length && home.directory ? home.directory : sourceUrl;
    for (let count = 0; count < MAX_PAGES && url && !visited.has(url); count++) {
      visited.add(url);
      let doc;
      try { doc = await this._page(url); } catch (error) {
        if (results.length <= (number - 1) * SEARCH_PAGE_SIZE) throw error;
        break;
      }
      this._remember(doc);
      for (const item of catalogue(doc)) {
        if (!seen.has(item.url) && words.every(word => item.title.toLowerCase().indexOf(word) !== -1)) results.push(item);
        seen.add(item.url);
      }
      if (results.length >= number * SEARCH_PAGE_SIZE) break;
      url = nextPage(doc);
    }
    return results.slice((number - 1) * SEARCH_PAGE_SIZE, number * SEARCH_PAGE_SIZE);
  }

  async detail(rawUrl) {
    const resolved = resolveUrl(rawUrl || sourceUrl, sourceUrl), direct = mediaType(resolved);
    if (direct && (resolved === this._direct()?.url || this._media.has(resolved) || navigationUrl(resolved, sourceUrl))) {
      return {title: cleanText(sourceName) || 'Video', cover: '', desc: '', episodes: [{title: 'Video', urls: [{name: cleanText(sourceName) || 'Video', url: resolved}]}]};
    }
    let doc = await this._page(rawUrl);
    if (siteRules) doc = await siteRules.parent(doc, url => this._page(url));
    const info = metadata(doc), playback = this._remember(doc);
    const groups = siteRules && await siteRules.groups(doc, url => this._page(url));
    if (groups) {
      for (const group of groups) for (const episode of group.urls) this._rememberEpisode(episode.url);
      return {...info, title: info.title || cleanText(sourceName), episodes: groups};
    }
    const episodes = siteRules?.episodes(doc) ?? episodeLinks(doc);
    if (!episodes.length && !playback.verified && (doc.numbered || (info.title && querySeries(doc.url)))) {
      const home = await this._page(sourceUrl);
      if (doc.numbered) {
        const prefix = episodePrefix(home.episodes);
        if (prefix) {
          for (const number of doc.numbered.numbers) {
            const url = navigationUrl(prefix + doc.numbered.slug + '-' + number, doc.url);
            if (url) episodes.push({name: 'Episodio ' + number, episodeNumber: number, url});
          }
        }
      } else {
        const matches = home.watchLinks.filter(link => link.series === doc.url);
        const unique = new Map(matches.map(link => [link.number, link.url]));
        for (const [number, url] of [...unique].sort((a, b) => a[0] - b[0])) {
          episodes.push({name: 'Episodio ' + number, episodeNumber: number, url});
        }
      }
    }
    for (const episode of episodes) {
      const type = mediaType(episode.url);
      if (type) this._rememberMedia(episode.url, doc.url); else this._rememberEpisode(episode.url);
    }
    if (!episodes.length && playback.verified && info.title) {
      episodes.push({name: info.title, url: doc.url});
      this._rememberEpisode(doc.url);
    }
    if (!info.title && !episodes.length) {
      const error = Error('No public title, episode links, or supported player were found on this page.');
      error.emptyDetail = true;
      throw error;
    }
    return {title: info.title || cleanText(sourceName), cover: info.cover, desc: info.desc,
      episodes: episodes.length ? [{title: 'Episodes', urls: episodes}] : []};
  }

  async watch(rawUrl) {
    const url = resolveUrl(rawUrl, sourceUrl), type = mediaType(url);
    if (type) {
      let page = this._media.get(url);
      if (!page && (url === this._direct()?.url || navigationUrl(url, sourceUrl))) page = sourceUrl;
      if (!page && !unsafeNavigation(url) && typeof this.savedEpisodePage === 'function') {
        // The host checks exact episode membership in this extension's saved details.
        page = navigationUrl(await this.savedEpisodePage(url), sourceUrl);
        if (page) this._rememberMedia(url, page);
      }
      if (page) return {type, url, headers: {Referer: page}};
    }
    const doc = await this._page(rawUrl), playback = this._remember(doc);
    if (playback.media.length) {
      const [first, ...others] = playback.media;
      const result = {type: first.type, url: first.url, headers: {Referer: doc.url}};
      if (others.length) result.playbackAlternatives = others.slice(0, 7);
      return result;
    }
    // Restoring a title from history may skip detail() in this instance.
    // Only the host can confirm exact membership in this source's saved list.
    if (!playback.verified && !this._episodePages.has(doc.url) &&
        typeof this.savedEpisodePage === 'function' &&
        navigationUrl(await this.savedEpisodePage(doc.url), sourceUrl)) {
      this._rememberEpisode(doc.url);
    }
    if (playback.verified || this._episodePages.has(doc.url)) return {type: 'browser', url: doc.url, headers: {}};
    throw Error('No public video or verified episode player was found on this page.');
  }

  async downloadEpisode(url) {
    const result = await this.watch(url);
    return result.type === 'browser' ? null : result;
  }
}
