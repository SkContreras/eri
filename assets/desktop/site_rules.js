// Legacy desktop compatibility. No remote scripts are loaded.
const siteRules = (() => {
// Some sites use a detail page per season, or publish episode links as
// literal JSON rather than anchors. Never execute the surrounding scripts.
function siteName(url) {
  return absoluteUrl(url).host.replace(/^www\./, '');
}

function linkedPages(doc, pattern) {
  if(doc.pageLinks) {
    const matches = new Map();
    for (const url of doc.pageLinks) {
      const match=pattern.exec(absoluteUrl(url).path);
      if (match) matches.set(url, match);
    }
    return matches;
  }
  const links = new Map();
  for (const node of doc.nodes) {
    if (node.tag !== 'a' || !node.attrs.href || excluded(node, true)) continue;
    const url = navigationUrl(node.attrs.href, doc.base);
    const match = url && pattern.exec(absoluteUrl(url).path);
    if (match && !links.has(url)) links.set(url, match);
  }
  return links;
}

function flvEpisodes(doc) {
  if (doc.flv) return doc.flv.slice();
  const rows = new Map();
  function add(raw, image) {
    const url = navigationUrl(raw, doc.base);
    const match = url && /^\/ver\/[^/]+-(\d+(?:\.\d+)?)\/?$/i.exec(absoluteUrl(url).path);
    if (!match || rows.size >= 3000) return;
    const number = Number(match[1]);
    const row = {name: 'Episodio ' + match[1], url};
    if (Number.isInteger(number)) row.episodeNumber = number;
    if (typeof image === 'string' && image) row.thumbnail = coverUrl(image, doc);
    rows.set(number, row);
  }
  for (const node of doc.nodes) {
    if (node.tag !== 'script' || !node.raw) continue;
    const literal = /\b(?:var|let|const)\s+episodes\s*=\s*(\[[\s\S]*?\])\s*(?:;|$)/.exec(node.raw);
    if (!literal) continue;
    let data;
    try { data = JSON.parse(literal[1]); } catch (_) { continue; }
    if (!Array.isArray(data)) continue;
    for (const entry of data.slice(0, 3000)) {
      if (Array.isArray(entry) && typeof entry[2] === 'string') add(entry[2], entry[3]);
    }
  }
  if (!rows.size) {
    for (const [url] of linkedPages(doc, /^\/ver\//)) add(url);
  }
  return [...rows.entries()].sort((a, b) => a[0] - b[0]).map(entry => entry[1]);
}

function sitePlayer(doc) {
  if (doc.siteVideo !== undefined) return doc.siteVideo;
  const site = siteName(doc.url), path = absoluteUrl(doc.url).path;
  const has = token => doc.nodes.some(n => tokenMatch(marker(n), token));
  if (site === 'cuevana3n.pro' && /^\/(?:pelicula\/[^/]+|serie\/[^/]+\/episodio-\d+x\d+)\/?$/.test(path)) {
    return has('tabs-video') && has('video-play|video-sandbox');
  }
  return site === 'animeflv.at' && /^\/ver\/[^/]+-\d+(?:\.\d+)?\/?$/.test(path) && has('video_box|capitcn');
}

async function cuevanaSeasons(doc, load) {
  const series = /^\/serie\/([^/]+)(?:\/temporada-(\d+))?\/?$/.exec(absoluteUrl(doc.url).path);
  if (!series) return [];
  const groups = new Map(), seasons = new Map();
  function collect(page, season) {
    const links = linkedPages(page, /^\/serie\/([^/]+)\/episodio-(\d+)x(\d+)\/?$/);
    for (const [url, match] of links) {
      const number = Number(match[2]), episode = Number(match[3]);
      if (match[1] !== series[1] || (season != null && season !== number) ||
          !Number.isInteger(number) || number > 200 || !Number.isSafeInteger(episode)) continue;
      if (!groups.has(number)) groups.set(number, new Map());
      const rows = groups.get(number);
      if (rows.size < 500) rows.set(episode, {name: 'Episodio ' + episode, episodeNumber: episode, url});
    }
  }
  collect(doc, series[2] ? Number(series[2]) : null);
  for (const [url, match] of linkedPages(doc, /^\/serie\/([^/]+)\/temporada-(\d+)\/?$/)) {
    const number = Number(match[2]);
    if (match[1] === series[1] && number <= 200 && number !== Number(series[2])) seasons.set(number, url);
  }
  // Bound requests and preserve completed seasons if a page is unavailable.
  const pending = [...seasons].slice(0, 20);
  const deadline = Date.now() + 6000;
  async function worker() {
    while (pending.length && Date.now() < deadline) {
      const [number, url] = pending.shift();
      try { collect(await load(url), number); } catch (_) { /* partial catalogue */ }
    }
  }
  await Promise.all([worker(), worker(), worker()]);
  const ascending = (a, b) => a[0] - b[0];
  return [...groups].sort(ascending).map(([number, rows]) => ({
    title: 'Temporada ' + number, seasonNumber: number,
    urls: [...rows].sort(ascending).map(entry => entry[1]),
  }));
}


return {
  player: sitePlayer,
  card(url, title) {
    if (url && siteName(url) === 'cuevana3n.pro') {
      const route = /^\/(pelicula|serie)\/([^/]+)(?:\/(?:temporada-\d+|episodio-\d+x\d+))?\/?$/.exec(absoluteUrl(url).path);
      if (!route) return;
      url = absoluteUrl(url).origin + '/' + route[1] + '/' + route[2];
      title = title.replace(/\s+Episodio\s+\d+x\d+$/i, '');
    }
    if (url && siteName(url) === 'animeflv.at' && !/^\/(?:anime|ver)\/[^/]+\/?$/.test(absoluteUrl(url).path)) return;
    return {url, title};
  },
  summary(doc, url) {
    return {
    siteVideo:sitePlayer(doc),
    pageLinks:['cuevana3n.pro','animeflv.at'].includes(siteName(url)) ? [...linkedPages(doc,/^\/(?:anime|serie)\//).keys()] : [],
    flv:siteName(url)==='animeflv.at'?flvEpisodes(doc):[],
    };
  },
  async parent(doc, load) {
    const site = siteName(doc.url);
    // A recent-release card on AnimeFLV points to an episode. Follow the
    // published backlink for this title, never a related series or guessed URL.
    if (site === 'animeflv.at') {
      const current = /^\/ver\/([^/]+)-\d+(?:\.\d+)?\/?$/.exec(absoluteUrl(doc.url).path);
      if (current) {
        for (const [url, match] of linkedPages(doc, /^\/anime\/([^/]+)\/?$/)) {
          if (match[1] !== current[1]) continue;
          try {
            const parent = await load(url);
            if (flvEpisodes(parent).length) doc = parent;
          } catch (_) { /* keep the selected episode */ }
          break;
        }
      }
    }
    return doc;
  },
  async groups(doc, load) {
    const site = siteName(doc.url);
    if (site === 'cuevana3n.pro' && /^\/serie\/[^/]+(?:\/temporada-\d+)?\/?$/.test(absoluteUrl(doc.url).path)) {
      return cuevanaSeasons(doc, load);
    }
    return null;
  },
  episodes(doc) {
    const site = siteName(doc.url);
    return site === 'animeflv.at' && /^\/anime\//.test(absoluteUrl(doc.url).path)
      ? flvEpisodes(doc) : sitePlayer(doc) ? [] : null;
  },
};
})();
