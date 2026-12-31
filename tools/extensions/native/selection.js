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
