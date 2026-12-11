// ==MiruExtension==
// @name         Animación libre
// @version      v1.0.0
// @author       Sameeri
// @lang         es
// @license      MIT
// @package      eriopenanimation
// @type         bangumi
// @webSite      https://commons.wikimedia.org
// @nsfw         false
// @description  Cortos de animación con licencia abierta y descargas autorizadas.
// ==/MiruExtension==

// Only these reviewed, openly licensed films are offered. Never use arbitrary
// Wikimedia file titles, HTML embeds or a playback URL as proof of permission.
const FILMS = [
  {id:"caminandes/1",name:"Llama Drama",number:1,seconds:90,
    file:"Caminandes-_Llama_Drama_-_Short_Movie.ogv",license:"CC BY 3.0",
    credits:"Pablo Vazquez, Beorn Leonard, Francesco Siddi; música y sonido: Jan Morgenstern"},
  {id:"caminandes/2",name:"Gran Dillama",number:2,seconds:146,
    file:"Caminandes,_Gran_Dillama_-_Blender_Foundation.webm",license:"CC BY-SA 3.0",
    credits:"Blender Foundation / Blender Institute"},
  {id:"caminandes/3",name:"Llamigos",number:3,seconds:150,
    file:"Caminandes_3_-_Llamigos_-_Blender_Animated_Short.webm",license:"CC BY 3.0",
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
    if (!/^https:\/\/(?:upload|thumb)\.wikimedia\.org\/wikipedia\/commons\/transcoded\/[a-f0-9]\/[a-f0-9]{2}\/[^?#]+\.mp4$/i.test(src)) continue;
    let name;
    try { name=decodeURIComponent(src.split("/").slice(-2,-1)[0]); } catch (_) { continue; }
    if (normalizedName(name)!==normalizedName(film.file)) continue;
    if (!result.some(row=>row.src===src)) result.push({src,height:Number(item.height)||0});
  }
  result.sort((a,b)=>b.height-a.height);
  return result.map(row=>row.src);
}

function media(url) {
  return {type:"mp4",url,downloadAllowed:true,headers:{...HEADERS},subtitles:[]};
}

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
      // One verified alternate host exists for episode 3. Do not infer
      // additional downloads from player pages or arbitrary URLs.
      if (!film.archive) throw new Error("Open media catalog unavailable");
    }
    if (film.archive && !sources.includes(film.archive)) sources.push(film.archive);
    if (!sources.length) throw new Error("No published MP4 rendition available");
    return {...media(sources[0]),downloadAlternatives:sources.slice(1,9).map(media)};
  }

  async downloadEpisode(id) { return this._resolve(id); }
  async watch(id) {
    const result=await this._resolve(id);
    if (!result) throw new Error("Unknown episode");
    return result;
  }
}
