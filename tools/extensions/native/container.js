async function eriContainer(ctx,episode,frame) {
  const host=eriHost(frame);
  if (!["mytsumi.com","animed23.online"].includes(host)) return null;
  let html=await eriPage(ctx,frame,episode);
  const play=html.match(/<a\b[^>]*\bid=["'](?:mytsumi|embed)-intro-play["'][^>]*>/i)?.[0];
  const next=eriAttr(play,"href");
  if (next && eriHost(next)===host && next!==frame) {
    html=await eriPage(ctx,next,frame);
    frame=next;
  }
  // Some episodes show a language selector before listing any players.
  // Only follow links actually offered by this container, once per language.
  const languages=new Map();
  for(const [tag] of html.matchAll(/<a\b[^>]*>/gi)){
    const link=eriAttr(tag,"href");
    const lang=link.match(/[?&]lang=(SUB|LAT|DUB|CAST)(?:&|$)/i)?.[1]?.toUpperCase();
    if (lang && eriHost(link)===host && link.split("?")[0]===frame.split("?")[0] &&
        link.startsWith(frame+"&") && !languages.has(lang)) languages.set(lang,link);
  }
  function players(text,prefix) {
    const options=[];
    for(const [tag] of text.matchAll(/<[^>]*\sdata-player-url=["'][^>]+>/gi)){
      const url=eriAttr(tag,"data-player-url");
      if (publicServer(url)) options.push({url,name:prefix+eriLabel(url)});
    }
    return options;
  }
  const primary=players(html,"");
  if (primary.length || !languages.size)
    return await eriPick(ctx,episode,primary,frame) || eriLiteral(html,frame);
  const groups=await Promise.all([...languages].map(async ([lang,link])=>{
    try {return {link,rows:players(await eriPage(ctx,link,frame),lang+" · ")};}
    catch (_) {return {link,rows:[]};}
  }));
  const first=groups[0];
  const result=await eriPick(ctx,episode,first.rows,first.link);
  if (!result) return null;
  for(const group of groups.slice(1)) {
    const counts=new Map();
    for(const {name,url} of group.rows.slice(0,12)) {
      const count=(counts.get(name)||0)+1;
      counts.set(name,count);
      result.serverChoices[name+(count>1?" "+count:"")]=url;
      ctx._eriPages.set(url,group.link);
    }
  }
  return result;
}
