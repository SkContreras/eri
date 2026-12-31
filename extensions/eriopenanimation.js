// ==MiruExtension==
// @name         Animación libre
// @version       v1.0.4
// @author       サメeri
// @lang         es
// @license      MIT
// @package       eriopenanimation
// @type         bangumi
// @webSite      https://commons.wikimedia.org
// @nsfw         false
// @description  Cortos de animación con licencia abierta y descargas autorizadas.
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/eriopenanimation.png
// ==/MiruExtension==

// Only these reviewed, openly licensed films are offered. Never use arbitrary
// Wikimedia file titles, HTML embeds or a playback URL as proof of permission.
const FILMS = [
  {id:"caminandes/1",name:"Llama Drama",number:1,seconds:90,
    file:"Caminandes-_Llama_Drama_-_Short_Movie.ogv",directory:"d/d0",license:"CC BY 3.0",
    credits:"Pablo Vazquez, Beorn Leonard, Francesco Siddi; música y sonido: Jan Morgenstern"},
  {id:"caminandes/2",name:"Gran Dillama",number:2,seconds:146,
    file:"Caminandes,_Gran_Dillama_-_Blender_Foundation.webm",directory:"8/8b",license:"CC BY-SA 3.0",
    credits:"Blender Foundation / Blender Institute"},
  {id:"caminandes/3",name:"Llamigos",number:3,seconds:150,
    file:"Caminandes_3_-_Llamigos_-_Blender_Animated_Short.webm",directory:"a/ab",license:"CC BY 3.0",
    credits:"Blender Foundation; dirección: Pablo Vazquez; música: Torin Borrowdale; sonido: Sander Houtman",
    archive:"https://archive.org/download/CaminandesLlamigos/Caminandes_%20Llamigos-1080p.mp4"}
];
const COVER = "https://commons.wikimedia.org/wiki/Special:FilePath/Caminandes_gran_dillama.png";
const CARD = {title:"Caminandes",url:"caminandes",cover:COVER,
  tags:["Animación","Comedia"],releaseDate:"2013",episodeCount:3};
const HEADERS = {"User-Agent":"Sameeri/1.0 (https://github.com/SkContreras/eri; Open animation)"};

function normalizedName(value) {
  return String(value || "").replace(/_/g," ").trim();
}

// Match only MP4 derivatives of this exact reviewed file. The public API may
// return a protocol-relative URL; normalize it without accepting other hosts.
function mp4Sources(data, film) {
  const pages = data?.query?.pages;
  const rows = Array.isArray(pages) ? pages : Object.values(pages || {});
  const expected = normalizedName("File:" + film.file);
  const found = rows.find(row=>row && !row.missing && normalizedName(row.title)===expected);
  const derivatives = found?.videoinfo?.[0]?.derivatives;
  if (!Array.isArray(derivatives)) return [];
  const result = [];
  for (const item of derivatives) {
    if (!item || typeof item.src !== "string") continue;
    const src = item.src.startsWith("//") ? "https:" + item.src : item.src;
    if (!/^https:\/\/(?:upload|thumb)\.wikimedia\.org\/wikipedia\/commons\/transcoded\/[a-f0-9]\/[a-f0-9]{2}\/[^?#]+\.(?:mp4|mpeg4\.mov)$/i.test(src)) continue;
    let name, basename;
    try {
      const parts=src.split("/");
      name=decodeURIComponent(parts[parts.length-2]);
      basename=decodeURIComponent(parts[parts.length-1]);
    } catch (_) { continue; }
    if (normalizedName(name)!==normalizedName(film.file) ||
        !src.includes("/transcoded/"+film.directory+"/") ||
        !basename.startsWith(film.file+".")) continue;
    // Standard muxed MP4 only; a video-only VP9 fragment can be named
    // .360p.video.vp9.mp4 and must not be offered as a complete film.
    const quality=/^(\d+)p\.(?:mp4|mpeg4\.mov)$/.exec(basename.slice(film.file.length+1));
    if (!quality) continue;
    if (!result.some(row=>row.src===src)) result.push({src,height:Number(quality[1])});
  }
  result.sort((a,b)=>b.height-a.height);
  return result.map(row=>row.src);
}

// Published 360p QuickTime/MPEG-4 rendition listed on each Commons file
// description. The canonical hash directory comes from the original-file
// link; MediaWiki names derivatives <original>.<transcode-key>.
// Keep this stable alternative if the metadata API is temporarily down.
function publishedMp4(film) {
  const name=encodeURIComponent(film.file);
  return "https://upload.wikimedia.org/wikipedia/commons/transcoded/"+
    film.directory+"/"+name+"/"+name+".360p.mpeg4.mov";
}

function media(url) {
  return {type:"mp4",url,downloadAllowed:true,headers:{...HEADERS},subtitles:[]};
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

export default class extends Extension {
  async load() {}
  async latest(page) { return Number(page)===1 ? [{...CARD}] : []; }
  async search(kw,page) {
    const query=String(kw||"").toLowerCase().trim();
    return Number(page)===1 && (!query || ["caminandes","animación libre","blender","open animation"]
      .some(value=>value.includes(query))) ? [{...CARD}] : [];
  }
  async detail(id) {
    if (id!=="caminandes") return {title:"No encontrado",episodes:[],headers:{}};
    const attribution = FILMS.map(f=>f.name+" — "+f.credits+" ("+f.license+").\n"+
      "https://commons.wikimedia.org/wiki/File:"+f.file).join("\n\n");
    return {title:CARD.title,cover:COVER,headers:{...HEADERS},
      desc:"Tres cortometrajes de animación de licencia abierta. Créditos y licencias:\n\n"+attribution+
        "\n\nhttps://creativecommons.org/licenses/by/3.0/\nhttps://creativecommons.org/licenses/by-sa/3.0/",
      episodes:[{title:"Cortometrajes · Creative Commons",seasonNumber:1,
        urls:FILMS.map(f=>({name:"Episodio "+f.number+" · "+f.name,url:f.id,
          episodeNumber:f.number,durationSeconds:f.seconds,downloadLocatorStable:true}))}]};
  }

  async _resolve(id) {
    const film=FILMS.find(row=>row.id===id);
    if (!film) return null;
    const sources=[];
    try {
      const path="/w/api.php?action=query&format=json&formatversion=2&prop=videoinfo&viprop=derivatives&titles="+
        encodeURIComponent("File:"+film.file);
      const response=await this.request(path,{headers:{...HEADERS},timeoutMs:10000});
      const data=typeof response==="string"?JSON.parse(response):response;
      sources.push(...mp4Sources(data,film));
    } catch (_) {
      // The curated public rendition does not depend on the metadata API.
    }
    const published=publishedMp4(film);
    if (!sources.includes(published)) sources.push(published);
    if (film.archive && !sources.includes(film.archive)) sources.push(film.archive);
    const choices=sources.filter(publicServer).map(media);
    if (!choices.length) return null;
    return {...choices[0],downloadAlternatives:choices.slice(1,9),playbackAlternatives:choices.slice(1,9)};
  }

  async downloadEpisode(id) { return this._resolve(id); }
  async watch(id) {
    const result=await this._resolve(id);
    if (!result) throw new Error("Unknown episode");
    return result;
  }
}
