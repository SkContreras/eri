// ==JiruHubExtension==
// @name          AnimeFLV
// @package       animeflv.at
// @version       v0.1.5
// @author       サメeri
// @lang          es
// @type bangumi
// @license MIT
// @webSite https://animeflv.at
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/animeflv.at.png
// ==/JiruHubExtension==

const sourceUrl = "https://animeflv.at/";
const sourceName = "";

// A deliberately bounded HTML adapter. It never evaluates a site's scripts or
// guesses API/search/episode endpoints. These helpers also run without DOMParser
// or the browser URL constructor in the embedded extension runtime.
const MAX_HTML = 1200000;
const MAX_NODES = 12000;
const MAX_ITEMS = 100;
const MAX_PAGES = 4;
const SEARCH_PAGE_SIZE = 24;
const CACHE_MS = 120000;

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
    throw Error('This source did not return a supported public HTML page.');
  }
  const root = {tag: 'root', attrs: {}, parent: null, children: []};
  const nodes = [], stack = [root];
  const pattern = /<!--[\s\S]*?-->|<![^>]*>|<\/?([a-z][\w:-]*)\b(?:"[^"]*"|'[^']*'|[^'">])*>/gi;
  const lower = html.toLowerCase();
  const voidTags = /^(?:area|base|br|col|embed|hr|img|input|link|meta|param|source|track|wbr)$/;
  let match, offset = 0;
  while ((match = pattern.exec(html))) {
    if (nodes.length >= MAX_NODES) throw Error('This public page is too complex for the generic adapter.');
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
      if (stack.length >= 60) throw Error('This public page is too deeply nested for the generic adapter.');
      stack.push(node);
    }
  }
  if (offset < html.length) stack[stack.length - 1].children.push(html.slice(offset));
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
    throw Error('This site requires a browser challenge or sign-in; a public HTML catalogue is required.');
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
function tokenMatch(value, words) { return new RegExp('(?:^|[\\s_-])(?:' + words + ')(?:$|[\\s_-])', 'i').test(value); }

function excluded(node, navigation) {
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
        tokenMatch(marker(current), 'menu|navbar|breadcrumb|breadcrumbs|pagination|pager|toolbar'))) return true;
  }
  return false;
}

function meaningfulTitle(value) {
  const title = cleanText(value);
  if (!title || /^(?:home|homepage|menu|next|previous|prev|more|read more|learn more|watch(?: now)?|play|download|search|sign in|log in|register|contact|about|privacy(?: policy)?|terms(?: of service)?|all (?:videos|series|episodes)|[›»←→‹«]+)$/i.test(title)) return '';
  return title;
}

function utilityUrl(url) {
  const parsed = absoluteUrl(url);
  return !parsed || (parsed.path === '/' && !parsed.query) ||
    /\.(?:css|js|json|xml|png|jpe?g|gif|webp|svg|ico|pdf|zip)(?:$)/i.test(parsed.path) ||
    /^\/(?:about|contact|help|faq|privacy|terms|feed|rss|search|categories|category|tags|tag)(?:\/|$)/i.test(parsed.path) ||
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
    if (node.tag === 'article' || tokenMatch(marker(node), 'card|tile|post|entry|result|video|series|movie|episode|item')) return node;
    if (/^(?:body|main|nav|header|footer)$/.test(node.tag)) break;
  }
  return anchor;
}

function nodeTitle(anchor, container) {
  const heading = descendants(container, n => /^h[1-6]$/.test(n.tag) || n.attrs.itemprop === 'name' || tokenMatch(marker(n), 'title'))[0];
  const image = descendants(anchor, n => n.tag === 'img')[0];
  return meaningfulTitle(textOf(heading)) || meaningfulTitle(anchor.attrs.title) ||
    meaningfulTitle(textOf(anchor, 240)) || meaningfulTitle(image && image.attrs.alt);
}

function metadata(doc) {
  function meta(names) {
    const node = doc.nodes.find(n => n.tag === 'meta' && names.indexOf((n.attrs.property || n.attrs.name || '').toLowerCase()) !== -1);
    return node ? node.attrs.content || '' : '';
  }
  const item = doc.structured.find(n => schemaType(n, ['tvseries', 'creativeworkseries', 'movie', 'videoobject', 'tvepisode', 'episode', 'article', 'blogposting', 'newsarticle'])) || {};
  const heading = doc.nodes.find(n => n.tag === 'h1' && !excluded(n));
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
  return {title, cover, desc: description};
}

function player(doc) {
  const media = [];
  let verified = false;
  function add(raw, mime) {
    const url = resolveUrl(valueUrl(raw), doc.base), type = mediaType(url, mime);
    if (type && !unsafeNavigation(url) && !media.some(row => row.url === url)) { media.push({type, url}); verified = true; }
  }
  for (const node of doc.nodes) {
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
  return {media, verified};
}

function catalogue(doc) {
  const rows = [], byUrl = Object.create(null);
  function add(title, rawUrl, cover) {
    title = meaningfulTitle(title);
    const url = navigationUrl(rawUrl, doc.base);
    if (!title || !url || url === withoutTracking(doc.url) || utilityUrl(url)) return;
    if (byUrl[url]) { if (!byUrl[url].cover && cover) byUrl[url].cover = cover; return; }
    if (rows.length >= MAX_ITEMS) return;
    const row = {title, url, cover: cover || ''};
    byUrl[url] = row;
    rows.push(row);
  }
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
  let visited = 0;
  for (const anchor of doc.nodes) {
    if (anchor.tag !== 'a' || !anchor.attrs.href || excluded(anchor) || visited++ >= 1600) continue;
    const container = cardContainer(anchor);
    const image = descendants(anchor, n => n.tag === 'img')[0];
    if (container === anchor && !image && !tokenMatch(marker(anchor), 'card|tile|post|entry|result|video|series|movie|item')) continue;
    add(nodeTitle(anchor, container), anchor.attrs.href, nodeCover(container, doc));
  }
  const playback = player(doc), info = metadata(doc);
  if (playback.verified && info.title && rows.length < MAX_ITEMS) {
    rows.unshift({title: info.title, url: doc.url, cover: info.cover, episodeCount: 1});
  }
  return rows;
}

function nextPage(doc) {
  for (const node of doc.nodes) {
    if (!/^(?:a|link)$/.test(node.tag) || !node.attrs.href || excluded(node, true)) continue;
    const rel = String(node.attrs.rel || '').toLowerCase().split(/\s+/);
    const label = textOf(node, 80).toLowerCase();
    if (rel.indexOf('next') === -1 && !(node.tag === 'a' &&
        (/^(?:next(?: page)?|older(?: posts)?|siguiente(?: página)?|próxima(?: página)?|[›»→])$/i.test(label) || tokenMatch(marker(node), 'next')))) continue;
    const url = navigationUrl(node.attrs.href, doc.base);
    if (url && url !== withoutTracking(doc.url) && !mediaType(url)) return url;
  }
  return '';
}

function searchSpec(doc) {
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

function episodeLinks(doc) {
  const rows = [], seen = Object.create(null);
  function add(rawUrl, rawName, cover) {
    const resolved = resolveUrl(rawUrl, doc.base);
    const url = mediaType(resolved) ? resolved : navigationUrl(rawUrl, doc.base);
    const name = meaningfulTitle(rawName);
    if (!url || !name || seen[url] || utilityUrl(url) || url === withoutTracking(doc.url) || rows.length >= 300) return;
    seen[url] = true;
    const row = {name, url};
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
    if (anchor.tag !== 'a' || !anchor.attrs.href || excluded(anchor)) continue;
    const image = descendants(anchor, n => n.tag === 'img')[0];
    const text = textOf(anchor, 240) || anchor.attrs.title || (image && image.attrs.alt) || '';
    let context = '';
    for (let node = anchor, depth = 0; node && depth < 4; node = node.parent, depth++) context += ' ' + marker(node);
    const resolved = resolveUrl(anchor.attrs.href, doc.base);
    if (!mediaType(resolved) && !tokenMatch(context, 'episode|episodes|episode-list|chapter|chapters|playlist|episodio|episodios|capitulo|capitulos') &&
        !/\b(?:episode|episodio|cap[ií]tulo|chapter|part)\s*\d|\bep[.\s_-]*\d|\bs\d+e\d+\b/i.test(text) &&
        !/\/(?:episodes?|watch|play)\//i.test(resolved)) continue;
    add(anchor.attrs.href, text, nodeCover(anchor, doc));
  }
  return rows;
}

// <eri:urls>
// Generado desde tools/extensions/native/urls.js
function publicServer(url) {
  if (typeof url !== "string" || url.length > 8192 || /[\s\\<>"'\x00-\x1f\x7f]/.test(url)) return false;
  const host = /^https:\/\/((?:[a-z0-9-]+\.)+[a-z]{2,63})(?::443)?(?=\/|[?#]|$)/i.exec(url);
  return !!host && !/\.(?:localhost|local|internal|lan|home|arpa)$/i.test(host[1]);
}

function directType(url) {
  if (/^https:\/\/(?:www\.)?(?:streamtape\.[a-z]+|mega\.nz|mega\.co\.nz|(?:www\.)?mediafire\.com)\//i.test(url)) return "";
  const path = url.split(/[?#]/, 1)[0];
  return /\.mp4$/i.test(path) ? "mp4" : /\.m3u8$/i.test(path) ? "hls" : "";
}

function webOnly(url) {
  return /^https:\/\/(?:[\w-]+\.)*mega\.(?:nz|co\.nz)(?:[/:?#]|$)/i.test(url);
}

// Keep MEGA in the server menu. Only the host can open the SDK stream.
function eriPlayerLink(url) {
  if (!webOnly(url)) return url;
  const match=/^https:\/\/(?:www\.)?mega\.(?:co\.)?nz\/(?:#!|embed\/!|(?:file|embed)\/)([A-Za-z0-9_-]{8})[!#]([A-Za-z0-9_-]{43})$/.exec(url);
  return match ? "https://mega.nz/embed/"+match[1]+"#"+match[2] : url;
}
// </eri:urls>
// <eri:media>
// Generado desde tools/extensions/native/media.js
const eriHost = url => /^https:\/\/([a-z0-9.-]+)(?::443)?(?=[/?#]|$)/i.exec(url)?.[1].toLowerCase() || "";
function eriClean(value) {
  return String(value || "").replace(/\\\//g,"/").replace(/&amp;|&#38;|\\u0026/gi,"&").trim();
}
function eriMedia(url, referer) {
  if (typeof url !== "string") return null;
  const type = directType(url);
  const guarded = type === "mp4" && !url.includes("#") &&
    /^https:\/\/[^/]+:183\//i.test(url) && publicServer(url.replace(":183/", "/"));
  if (!type || (!guarded && !publicServer(url))) return null;
  return {type,url,headers:{Referer:referer},...(guarded ? {downloadAllowed:false} : {})};
}
function eriLiteral(html, referer) {
  if (typeof html !== "string") return null;
  // Only player fields and media tags. Never execute a provider's JavaScript.
  const fields = /(?:<(?:video|source)\b[^>]*?\s(?:data-)?src\s*=|(?:^|[{\s,])["']?(?:src|file|url)["']?\s*:)\s*["']([^"'<>\s]+)["']/gi;
  for (const [,raw] of html.matchAll(fields)) {
    let url = eriClean(raw);
    if (url.startsWith("//")) url = "https:" + url;
    if (url.startsWith("/") && eriHost(referer)) url = "https://" + eriHost(referer) + url;
    const media = eriMedia(url, referer);
    if (media) return media;
  }
  return null;
}
// </eri:media>
// <eri:voe>
// Generado desde tools/extensions/native/voe.js
// Adaptador de Voe del lector TioAnime de JiruHub (MIT).
class EriVoe {
  constructor(read,page) { this.read=read; this.page=page; }
  _base() { return "https://" + eriHost(this.page); }
  _get(url,ref) { return publicServer(url) ? this.read(url,ref) : ""; }
  _err() { return null; }
  async _watchVoe(embedUrl) {
    let playerUrl = embedUrl;
    let html = await this._get(playerUrl, await this._base() + "/");
    if (typeof html !== "string" || !html) return this._err("voe-page");
    const redirect = html.match(/window\.location\.href\s*=\s*['"](https:\/\/[^'"\s]+)['"]/i);
    if (redirect && redirect[1] !== playerUrl) {
      playerUrl = redirect[1];
      html = await this._get(playerUrl, embedUrl);
    }
    if (typeof html !== "string" || !html) return this._err("voe-page");
    // El reproductor incluye una URL de muestra fuera de su configuración JSON.
    const scripts = /<script\b[^>]*\btype=["']application\/json["'][^>]*>([\s\S]*?)<\/script>/gi;
    let script;
    while ((script = scripts.exec(html)) !== null) {
      try {
        const entry = JSON.parse(script[1]);
        if (!Array.isArray(entry) || typeof entry[0] !== "string") continue;
        const config = this._voeConfig(entry[0]);
        const headers = { Referer: playerUrl };
        if (publicServer(config.direct_access_url)) {
          return { type: "mp4", url: config.direct_access_url, headers };
        }
        if (publicServer(config.source)) return { type: "hls", url: config.source, headers };
      } catch (_) {
        // Puede haber otros bloques JSON en la página.
      }
    }
    return this._err("voe-source");
  }

  _voeConfig(value) {
    const rotated = value.replace(/[a-z]/gi, (c) => {
      const first = c <= "Z" ? 65 : 97;
      return String.fromCharCode(first + (c.charCodeAt(0) - first + 13) % 26);
    });
    const data = rotated.replace(/@\$|\^\^|~@|%\?|\*~|!!|#&|_/g, "");
    const unpack = (s) => CryptoJS.enc.Base64.parse(s).toString(CryptoJS.enc.Latin1);
    const reversed = Array.from(unpack(data), c => String.fromCharCode(c.charCodeAt(0) - 3));
    return JSON.parse(unpack(reversed.reverse().join("")));
  }

}
// </eri:voe>
// <eri:players>
// Generado desde tools/extensions/native/players.js
function yourUploadVideo(url) {
  return typeof url === "string" && url.length <= 8192 &&
    !/[\s\\<>"'#\x00-\x1f\x7f]/.test(url) &&
    /^https:\/\/vidcache\.net:8161\/[^?]+\.mp4(?:\?.*)?$/i.test(url);
}
function eriAttr(tag, name) {
  return eriClean(new RegExp("\\s"+name+"\\s*=\\s*([\"'])(.*?)\\1","i").exec(tag)?.[2]);
}
async function eriPage(ctx,url,referer) {
  if (!publicServer(url)) return "";
  const body = await ctx.request("",{timeoutMs:4800,headers:{"Miru-Url":url,Referer:referer}});
  return typeof body === "string" ? body : "";
}
async function eriOK(html, url, read) {
  for (const [,,raw] of html.matchAll(/\bdata-options=(["'])(.*?)\1/gi)) {
    try {
      const data = JSON.parse(raw.replace(/&quot;|&#34;/g,'"').replace(/&amp;/g,'&'));
      const metadata = data.flashvars?.metadata;
      const info = typeof metadata === "string" ? JSON.parse(metadata) : metadata;
      for (const candidate of [info?.hlsMasterPlaylistUrl,info?.ondemandHls]) {
        if (!publicServer(candidate) || directType(candidate)!=="hls") continue;
        try {
          const manifest=await read(candidate,url);
          if (typeof manifest==="string" && manifest.trimStart().startsWith("#EXTM3U"))
            return {type:"hls",url:candidate,headers:{Referer:url}};
        } catch (_) {}

      }
      for (const v of info?.videos || []) {
        if (publicServer(v.url) && /^video\/mp4$/i.test(v.contentType || ""))
          return {type:"mp4",url:v.url,headers:{Referer:url}};
      }
    } catch (_) {}
  }
  return null;
}
async function eriResolve(ctx,url,page,read) {
  const media = eriMedia(url,page);
  if (media) return media;
  if (!publicServer(url) || webOnly(url)) return null;
  const host = eriHost(url);
  const get = read || ((u,r)=>eriPage(ctx,u,r));
  if (/^(?:www\.)?voe\.sx$/.test(host)) {
    const player = new EriVoe(get, page);
    const result = await player._watchVoe(url);
    return publicServer(result?.url) ? result : null;
  }
  if (/^(?:www\.)?streamtape\./.test(host)) return null;
  const html = await get(url,page);
  if (typeof html !== "string") return null;
  if (/(?:^|\.)ok\.ru$/.test(host)) return eriOK(html,url,get);
  return eriPlayerMedia(ctx,html,url);
}
async function eriPlayerMedia(ctx,html,url) {
  if (/^(?:www\.)?yourupload\.com$/.test(eriHost(url))) {
    const raw=eriClean(html.match(/\bfile\s*:\s*["']([^"']+)["']/i)?.[1] ||
      html.match(/["'](https:\/\/vidcache\.net:8161\/[^"']+)["']/i)?.[1]);
    if (yourUploadVideo(raw) && String(await ctx.getSetting?.("youruploadNative"))==="true")
      return {type:"mp4",url:raw,downloadAllowed:false,headers:{Referer:url,Origin:"https://www.yourupload.com"}};
  }
  return eriLiteral(html,url);
}
function eriLabel(url) {
  if (webOnly(url)) return "Mega";
  const host=eriHost(url).replace(/^www\./,"");
  return ({"voe.sx":"Voe","mp4upload.com":"MP4Upload","yourupload.com":"YourUpload",
    "archive.org":"Archive.org","mega.nz":"Mega","ok.ru":"OK.ru","ytplay.rpmvid.com":"RPMvid",
    "player.abyssplayer.com":"AbyssPlayer","bysesukior.com":"Byse"})[host] || host;
}
function eriOrder(url) {
  if (directType(url)) return 0;
  if (webOnly(url) || /^(?:www\.)?streamtape\./.test(eriHost(url))) return 9;
  return ({"MP4Upload":1,"Voe":2,"OK.ru":3,"YourUpload":4})[eriLabel(url)] || 5;
}
// </eri:players>
// <eri:selection>
// Generado desde tools/extensions/native/selection.js
async function eriPick(ctx,episode,items,referer=episode) {
  const choices=new Map(), seen=new Set();
  for (const item of items) {
    const url=eriPlayerLink(eriClean(item.url));
    if (!publicServer(url) || seen.has(url) || choices.size>=32) continue;
    const label=String(item.name || eriLabel(url)).replace(/[\x00-\x1f\x7f]/g," ").trim().slice(0,58);
    if (!label) continue;
    let name=label, i=1;
    while(choices.has(name)) name=label+" "+(++i);
    choices.set(name,url);
    seen.add(url);
  }
  if (!choices.size) return null;
  const sorted=[...choices].sort((a,b)=>eriOrder(a[1])-eriOrder(b[1]));
  const serverChoices=Object.fromEntries(sorted);
  const headers={"X-Servers":JSON.stringify(serverChoices),
    "X-Server-Referers":JSON.stringify(Object.fromEntries(sorted.map(([k])=>[k,referer])))};
  const memory=ctx._eriPages ||= new Map();
  for (const [,url] of sorted) memory.set(url,referer);
  while(memory.size>160) memory.delete(memory.keys().next().value);
  const start=Date.now();
  for (const [name,url] of sorted.slice(0,5)) {
    if (Date.now()-start>11500 || eriOrder(url)===9) break;
    try {
      const result=await eriResolve(ctx,url,referer);
      if (!result || !['mp4','hls'].includes(result.type) ||
          !(publicServer(result.url) || (result.downloadAllowed===false && (eriMedia(result.url,referer) || yourUploadVideo(result.url))))) continue;
      return {...result,serverChoices,browserFallbackUrl:episode,
        headers:{...result.headers,...headers,"X-Primary-Server":name}};
    } catch (_) {}
  }
  return {type:"browser",url:episode,headers,serverChoices};
}
async function eriSelected(ctx,url,root) {
  if (!publicServer(url)) return null;
  const previous=ctx._eriPages?.get(url);
  if (!previous && !/^(?:www\.)?(?:flixcloud\.cc|player\.zilla-networks\.com|animeav1\.uns\.bio|byselapuix\.com|streamtape\.com|mp4upload\.com|voe\.sx|yourupload\.com|ok\.ru|archive\.org|mega\.nz|bysesukior\.com|ytplay\.rpmvid\.com|player\.abyssplayer\.com)$/.test(eriHost(url))) return null;
  try {
    const media=await eriResolve(ctx,url,previous || root);
    if (media) return media;
  } catch (_) {}
  return {type:"browser",url};
}
// </eri:selection>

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
    if (cached && Date.now() - cached.at < CACHE_MS) return cached.doc;
    if (this._pending.has(url)) return this._pending.get(url);
    const pending = Promise.resolve().then(async () => {
      const raw = await this.request('', {publicSource: true, timeoutMs: 8000,
        headers: {'Miru-Url': url, Accept: 'text/html,application/xhtml+xml', Referer: sourceUrl}});
      const doc = parseHtml(raw, url);
      const list = String(raw).match(/\bvar\s+videos\s*=\s*(\[[^;]{1,24000}\])\s*;/);
      if (list) try {
        const rows = JSON.parse(list[1]);
        doc.eriServers = rows.filter(v=>publicServer(v?.code)).map(v=>({name:v.title||v.server,url:v.code}));
        doc.eriFrame = rows.find(v=>/^https:\/\/(?:www\.)?mp4upload\.com\/embed-[a-z0-9]+\.html$/i.test(v?.code))?.code;
      } catch (_) {}
      this._cache.delete(url);
      this._cache.set(url, {at: Date.now(), doc});
      while (this._cache.size > 10) this._cache.delete(this._cache.keys().next().value);
      return doc;
    });
    this._pending.set(url, pending);
    try { return await pending; } finally { this._pending.delete(url); }
  }

  _remember(doc) {
    const playback = player(doc);
    for (const media of playback.media) this._rememberMedia(media.url, media.type);
    return playback;
  }

  _rememberMedia(url, type) {
    this._media.set(url, type);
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
      const doc = await this._page(url);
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

  async search(keyword, page) {
    const query = cleanText(keyword, 160), number = Math.max(1, Math.floor(Number(page) || 1));
    if (!query) return this.latest(number);
    if (number > Math.ceil(MAX_ITEMS * MAX_PAGES / SEARCH_PAGE_SIZE)) return [];
    const direct = this._direct();
    if (direct) return number === 1 && cleanText(sourceName).toLowerCase().indexOf(query.toLowerCase()) !== -1 ? this.latest(1) : [];
    const home = await this._page(sourceUrl), spec = searchSpec(home);
    if (spec) return number > MAX_PAGES ? [] : this._cataloguePage(searchUrl(spec, query), number);
    const words = query.toLowerCase().split(/\s+/), results = [], visited = new Set(), seen = new Set();
    let url = sourceUrl;
    for (let count = 0; count < MAX_PAGES && url && !visited.has(url); count++) {
      visited.add(url);
      const doc = await this._page(url);
      this._remember(doc);
      for (const item of catalogue(doc)) {
        if (!seen.has(item.url) && words.every(word => item.title.toLowerCase().indexOf(word) !== -1)) results.push(item);
        seen.add(item.url);
      }
      url = nextPage(doc);
    }
    return results.slice((number - 1) * SEARCH_PAGE_SIZE, number * SEARCH_PAGE_SIZE);
  }

  async detail(rawUrl) {
    const resolved = resolveUrl(rawUrl || sourceUrl, sourceUrl), direct = mediaType(resolved);
    if (direct && (resolved === this._direct()?.url || this._media.has(resolved) || navigationUrl(resolved, sourceUrl))) {
      return {title: cleanText(sourceName) || 'Video', cover: '', desc: '', episodes: [{title: 'Video', urls: [{name: cleanText(sourceName) || 'Video', url: resolved}]}]};
    }
    const doc = await this._page(rawUrl), info = metadata(doc), playback = this._remember(doc);
    const episodes = episodeLinks(doc);
    for (const episode of episodes) {
      const type = mediaType(episode.url);
      if (type) this._rememberMedia(episode.url, type); else this._rememberEpisode(episode.url);
    }
    if (!episodes.length && (playback.verified || doc.eriFrame || /^https:\/\/animeflv\.at\/ver\//.test(doc.url)) && info.title) {
      episodes.push({name: info.title, url: doc.url});
      this._rememberEpisode(doc.url);
    }
    if (!info.title && !episodes.length) throw Error('No public title, episode links, or supported player were found on this page.');
    return {title: info.title || cleanText(sourceName), cover: info.cover, desc: info.desc,
      episodes: episodes.length ? [{title: 'Episodios', urls: episodes}] : []};
  }

  async watch(rawUrl) {
    const chosen = await eriSelected(this,rawUrl,sourceUrl);
    if (chosen) return chosen;
    const url = resolveUrl(rawUrl, sourceUrl), type = mediaType(url);
    if (type && (url === this._direct()?.url || this._media.has(url) || navigationUrl(url, sourceUrl))) {
      return {type, url, headers: {Referer: sourceUrl}};
    }
    const doc = await this._page(rawUrl), playback = this._remember(doc);
    if (playback.media.length) return {type: playback.media[0].type, url: playback.media[0].url, headers: {Referer: doc.url}};
    if (doc.eriServers?.length) {
      const result = await eriPick(this,doc.url,doc.eriServers);
      if (result) return result;
    }
    if (doc.eriFrame || /^https:\/\/animeflv\.at\/ver\//.test(doc.url) || playback.verified || this._episodePages.has(doc.url)) return {type: 'browser', url: doc.url, headers: {}};
    throw Error('No public video or verified episode player was found on this page.');
  }

  async downloadEpisode(url) {
    const result = await this.watch(url);
    return result.type === 'browser' ? null : result;
  }
}
