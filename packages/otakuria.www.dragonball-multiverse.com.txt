// ==JiruHubExtension==
// @name Dragon Ball Multiverse
// @version v0.2.1
// @author サメeri
// @lang es
// @license MIT
// @icon https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/otakuria.www.dragonball-multiverse.com.png
// @package otakuria.www.dragonball-multiverse.com
// @type manga
// @webSite https://www.dragonball-multiverse.com
// @nsfw false
// ==/JiruHubExtension==
// Motor común para las fuentes HTML del directorio de Otakuria.
// Las respuestas se tratan como datos. Nunca se ejecutan scripts de terceros.
export default class extends Extension {
  get site() { return {"i":27,"name":"Dragon Ball Multiverse","url":"https://www.dragonball-multiverse.com","pkg":"eu.kanade.tachiyomi.extension.all.dragonballmultiverse","adult":false,"id":"otakuria.www.dragonball-multiverse.com","origin":"https://www.dragonball-multiverse.com","home":"/es/chapters.html","mode":"dbm","pattern":"^/es/chapters\\.html\\?comic=[\\w-]+$"}; }
  clean(s) {
    return (s || "").replace(/<[^>]*>/g," ").replace(/&amp;/g,"&")
      .replace(/&nbsp;/g," ").replace(/&#0?39;|&#8217;/g,"’").replace(/&quot;/g,'"')
      .replace(/&#8211;/g,"–").replace(/\s+/g," ").trim();
  }
  attr(tag, key) {
    const m = (tag || "").match(new RegExp("\\s"+key+"\\s*=\\s*([\"'])(.*?)\\1","is"));
    return m ? m[2].trim().replace(/&amp;/g,"&") : "";
  }
  full(s, ref="/") {
    s = (s || "").trim().replace(/&amp;/g,"&");
    if (!s || /^(?:#|javascript:|data:|blob:|mailto:)/i.test(s)) return "";
    if (s.startsWith("//")) return "https:"+s;
    if (/^https?:\/\//i.test(s)) return s.replace(/^http:/,"https:");
    return this.site.origin + (s.startsWith("/") ? s : ref.split("?")[0].replace(/[^/]*$/,"") + s);
  }
  path(s, ref) {
    const a=this.full(s,ref);
    return a.startsWith(this.site.origin+"/") ? a.slice(this.site.origin.length).split("#")[0] : "";
  }
  image(tag,ref) {
    for (const attr of ["data-src","data-url","data-original","data-lazy-src","data-cfsrc","src"]) {
      const u=this.full(this.attr(tag,attr),ref);
      if (u && !/placeholder|loader\.gif|aviso\.webp|default-avatar|gravatar\.com/i.test(u)) return u;
    }
    return "";
  }
  links(html,ref) {
    const result=[];
    html=html.replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi,"");
    for(const m of html.matchAll(/<a\b([^>]*)>([\s\S]*?)<\/a\s*>/gi)) {
      const path=this.path(this.attr(m[1],"href"),ref);
      if(path) result.push({path, label:this.clean(m[2]), title:this.attr(m[1],"title"), img:m[2].match(/<img\b[^>]*>/i)?.[0]});
    }
    return result;
  }
  async html(path,options) {
    if (!/^\/(?!\/)/.test(path)) throw Error("Ruta de lectura inválida");
    const body=await this.request(path,options);
    if(typeof body!=="string" || /<title[^>]*>\s*(Just a moment|Access denied|Attention Required|404|Página no encontrada)/i.test(body))
      throw Error("La fuente no devolvió contenido público");
    return body;
  }
  async latest(page=1){return this.search("",page);}
  async search(term,page=1) {
    const cfg=this.site, word=encodeURIComponent(term);
    if(cfg.mode==="m440" && term) {
      if(page>1)return [];
      const matches=await this.request("/search?q="+word);
      return matches.map(item=>({title:item.value,url:this.path(this.attr(item.label,"href")),cover:this.image(item.label,"/")})).filter(r=>r.url);
    }
    const query=term && cfg.search ? cfg.search.replace("{q}",word) : "";
    const start=query||cfg.home;
    if(page>1 && !cfg.wp && !start.includes("{page}"))return [];
    const path=start.includes("{page}") ? start.replace("{page}",page) :
      page===1 ? start : cfg.home+"page/"+page+"/"+(query?query.slice(query.indexOf("?")):"");
    const body=await this.html(path);
    const books=new Map();
    const pattern=new RegExp(cfg.pattern || "^/(?:wp/|[\\w-]+/)?(?:manga|manhwa|manhua|mangas|comics?|series?|obra|info|ver|tmo|mg|sr2|strips|novelas|title|book|webtoon|doujinshi|gallery|g|doujin|album|hentai|contenido|proyecto|biblioteca)/(?:\\d+/)?[^/?#]+/?$|^/library/\\w+/\\d+/[^/]+/?$|^/manga\\.php\\?id=\\d+$","i");
    for(const a of this.links(body,path)) {
      if(a.path.includes("/manga/list-mode")||!pattern.test(a.path)||/\/(?:list-mode|genre|author|page|status|filter|login|buscar|random|genres|feed)\/?$/i.test(a.path))continue;
      const prev=books.get(a.path);
      const cover=this.image(a.img,path)||prev?.cover||"";
      const slug=a.path.replace(/\/$/,"").split("/").pop().replace(/-/g," ");
      const name=this.clean(a.title || this.attr(a.img,"alt") || (a.label.length<135 && a.label));
      const title=cfg.mode==="dbm" ? "DB Multiverse · "+a.path.split("=").pop() : name && !/^(cap[ií]tulo|leer|ver|portada|manga|chapter|imagen)(?:\s*\d.*)?$/i.test(name) ? name : prev?.title||slug;
      if(title)books.set(a.path,{title,cover,url:a.path});
    }
    let rows=Array.from(books.values());
    if(!rows.length && query)return [];
    if(!rows.length)throw Error("No se encontraron fichas públicas en "+cfg.name);
    if(term && !query) rows=rows.filter(b=>this.clean(b.title+" "+b.url.replace(/-/g," ")).toLowerCase().includes(term.toLowerCase()));
    return rows;
  }
  async detail(path){
    const cfg=this.site,html=await this.html(path);
    const meta=key=>this.attr((html.match(/<meta\b[^>]*>/gi)||[]).find(t=>this.attr(t,"property")==="og:"+key),"content");
    const title=this.clean(html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i)?.[1]||meta("title")||html.match(/<title[^>]*>(.*?)<\/title>/i)?.[1]);
    const cover=this.full(meta("image"),path)||this.image(html.match(/<img\b[^>]*(?:cover|portada|wp-post-image)[^>]*>/i)?.[0],path);
    const result={title,cover,desc:this.clean(meta("description")),episodes:[]};
    if(cfg.mode==="dbm"){
      const urls=[];
      for(const a of this.links(html,path)){
        if(!/^\/es\/[\w-]+-\d+\.html$/.test(a.path)||!/^\d/.test(a.label))continue;
        urls.push({name:"Página "+a.label,url:a.path});
      }
      if(!urls.length)throw Error("Sin páginas disponibles");
      result.title="DB Multiverse · "+path.split("=").pop();
      result.episodes=[{title:"es",urls}];
      return result;
    }
    if(cfg.mode==="webtoon"){
      const urls=new Map();
      const append=body=>{
        for(const a of this.links(body,path)){
          const n=a.path.match(/\/viewer\?title_no=(\d+)&episode_no=(\d+)/);
          if(n && path.endsWith("="+n[1]))urls.set(Number(n[2]),{name:"Episodio "+n[2],url:a.path});
        }
      };
      append(html);
      // Only follow pagination actually offered on the series page.
      const more=this.links(html,path).map(a=>a.path).filter(u=>u.startsWith(path+"&page="));
      for(const u of [...new Set(more)].slice(0,3))try{append(await this.html(u))}catch{break}
      if(!urls.size)throw Error("No hay episodios públicos");
      result.episodes=[{title:"es",urls:[...urls.keys()].sort((a,b)=>a-b).map(k=>urls.get(k))}];
      return result;
    }
    const urls=new Map(),root=path.split("?")[0].replace(/\/$/,"")+"/";
    const list=html.match(/id=["']chapterlist["'][^>]*>([\s\S]*?)<\/ul>/i);
    let content=list?.[1]||html;
    if(!list && /id=["']manga-chapters-holder|id=["']manga-chapters|wp-manga-chapter/i.test(html) && !/<li[^>]+wp-manga-chapter/i.test(html)) {
      try { content=await this.html(root+"ajax/chapters/",{method:"POST",headers:{"X-Requested-With":"XMLHttpRequest",Referer:cfg.origin+path}}); }catch{}
    }
    for(const a of this.links(content,path)){
      if(/['"{}+]|\/(?:privacy-policy|resenas|capitulos|feed|reviews|report|comentarios|politica-de-privacidad)(?:\/|$)/i.test(a.path))continue;
      if(a.path===path || /(?:[?&](?:replytocom|share)=|\/(?:page|feed|comment-page|genre|author|login|download)\/)/i.test(a.path))continue;
      if(cfg.mode==="zona" && /^\/view_uploads\/\d+/.test(a.path)){
        urls.set(a.path,{url:a.path,name:a.label||"Capítulo "+(urls.size+1)});
        continue;
      }
      const nested=a.path.startsWith(root)&&a.path.length>root.length;
      if(!list && !nested && !/^\/(?:leer|lectura|lector|read|chapter|capitulo|hz2|viewer|ver-capitulo|reader|chapters)[/.]/i.test(a.path))continue;
      if(!list&&!nested && !/cap[ií]tulo|chapter|episodio|\d/i.test(a.label+a.path))continue;
      const last=a.path.replace(/\/$/,"").split("/").pop();
      const number=(a.label.match(/(?:cap(?:[ií]tulo)?\.?|chapter|tomo|episodio)\s*#?\s*(\d+(?:\.\d+)?)/i)||last.match(/^(?:chapter-|capitulo-)?(\d+(?:\.\d+)?)/i))?.[1];
      const name=number ? "Capítulo "+number : (a.label||a.title||last).slice(0,130);
      if(!urls.has(a.path))urls.set(a.path,{url:a.path,name});
    }
    let chapters=Array.from(urls.values());
    if(cfg.mode==="strip")chapters=[{name:"Leer tira",url:path}];
    if(!chapters.length)throw Error("Sin capítulos públicos compatibles en "+cfg.name);
    if(chapters.every(c=>/^Capítulo [\d.]+$/.test(c.name)))chapters.sort((a,b)=>parseFloat(a.name.slice(9))-parseFloat(b.name.slice(9)));
    result.episodes=[{title:"es",urls:chapters}];
    return result;
  }
  async watch(path) {
    const html=await this.html(path),cfg=this.site;
    const pages=new Set();
    if(cfg.mode==="webtoon"){
      const box=html.match(/<div[^>]+id="_imageList"[^>]*>([\s\S]*?)<\/div>/)?.[1]||"";
      for(const tag of box.match(/<img\b[^>]*>/gi)||[]){
        const url=this.attr(tag,"data-url");
        if(/^https:\/\/webtoon-phinf\.pstatic\.net\//.test(url))pages.add(url.replace(/ /g,"%20"));
      }
      if(!pages.size)throw Error("Episodio sin imágenes públicas");
      return {urls:[...pages],headers:{Referer:cfg.origin+"/"}};
    }
    if(cfg.mode==="nanase"){
      for(const m of html.matchAll(/https:\/\/img\.nanaseproject\.com\/manga\/[^"\\\s<>]+?\.(?:webp|jpg|png)/gi)){
        if(m[0].includes(path.split("?")[0]+"/"))pages.add(m[0]);
      }
    }
    const region=html.match(/<(?:div|section)\b[^>]*id=["'](?:readerarea|comic|reader-area|chapter-images)["'][^>]*>([\s\S]*?)<\/(?:div|section)>/i)?.[1];
    for(const img of html.match(/<img\b[^>]*>/gi)||[]){
      const u=this.image(img,path);
      if(!u || (cfg.mode==="olympus" && u.includes("/cp/")) || /data-cwr=|data-verify=|logo|avatar|banner|thumb|\/ads\/|\.svg\b/i.test(img))continue;
      if(cfg.mode==="dbm" && /DBM PAGE IMAGE/i.test(img)||region?.includes(img)||/wp-manga-chapter-img|page-img|reader-img|reader-page|pg-src|manga-image|chapter-image|chapter-img|page-break|pagina\s*\d|página\s*\d|(?:id|alt)=["'](?:image-|page-?)\d|\/(?:capitulos|chapters|pages|online|WP-manga\/data)\//i.test(img)
        ||cfg.mode==="blogger"&&/blogger\.googleusercontent/.test(u)
        ||cfg.mode==="strip"&&/\/images\/\d+_/.test(u))pages.add(u);
    }
    const json=html.match(/ts_reader\.run\(\s*(\{[^\n]*?\})\s*\);/);
    if(json)try{for(const u of JSON.parse(json[1]).sources[0].images)pages.add(this.full(u,path));}catch{}
    if(cfg.mode==="nuxt"||cfg.mode==="paged"){
      for(const m of html.matchAll(/"https:(?:\\.|[^"\\\n]){1,1024}\.(?:webp|jpg|png)"/gi)){
        try{const u=JSON.parse(m[0]);if(/\/WP-manga\/data\/|img\.manhuako\.net\/manga\//i.test(u))pages.add(u);}catch{}
      }
    }
    if(cfg.mode==="paged" && pages.size>1){
      const order=Array.from(pages);
      pages.clear();
      for(const u of order.filter(u=>/\/WP-manga\/data\//i.test(u)))pages.add(u);
    }
    const urls=Array.from(pages).filter(u=>/^https:\/\//.test(u));
    if(!urls.length)throw Error("No hay páginas públicas compatibles en "+cfg.name);
    return {urls,headers:{Referer:cfg.origin+"/"}};
  }
}
