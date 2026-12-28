// Device credentials, OAuth sessions and pairing tickets never reach Postgres
// as plaintext. This endpoint accepts only public app keys and authenticates
// each operation using a device proof or a Supabase-verified social account.
const max=2097152;
const attachments=new Set(['share_extension','get_extension']);
const playbacks=new Set(['activity_start','activity_keep','activity_end','activity_read']);
const social=new Set([...playbacks,...attachments,'enable','list','away','visible','delete_card','request','accept','remove','invite','dismiss','profile','picture','edit','chat','send','seen']);
const forum=new Set(['discuss','publish','withdraw','report','resolve','reports','rankings','rate']);
const managed=new Set(['create','read','write','erase','ticket','enroll','revoke','rename','unlink','devices']);
const proof=(x:unknown):x is string=>typeof x==='string' && /^[A-Za-z0-9_-]{43}$/.test(x);
function label(x:unknown,len:number):x is string{
  return typeof x==='string' && !!x.trim() && Array.from(x).length<=len && !/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(x);
}
async function digest(value:string) {
  const b=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(value));
  return Array.from(new Uint8Array(b),x=>x.toString(16).padStart(2,'0')).join('');
}
const aliasPattern=/^[a-z0-9][a-z0-9_]{2,23}$/;
function alias(x:unknown):x is string{
  return typeof x==='string' && aliasPattern.test(x) && !/^[a-f0-9]{12}$/.test(x);
}
function artwork(x:unknown,avatar:boolean,meme=false){
  if(typeof x!=='string')return false;
  if((avatar?/^a[0-5]$/:/^c[0-2]$/).test(x))return true;
  // The desktop decoder resizes and re-encodes a single frame as PNG.
  // Accept only that format and cap pixel count as well as bytes.
  if(x.length>(meme?960004:avatar?360004:1280004)||!/^png:[a-zA-Z0-9+/]+={0,2}$/.test(x))return false;
  try{
    const head=Uint8Array.from(atob(x.slice(4,48)),c=>c.charCodeAt(0));
    if(head.length!==33||![137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82].every((v,i)=>head[i]===v))return false;
    const meta=new DataView(head.buffer),width=meta.getUint32(16),height=meta.getUint32(20);
    return (x.length-4)%4===0 && width>0 && height>0 && width<=(meme?480:avatar?256:960) &&
      height<=(meme?480:avatar?256:320) && head[24]===8 && [2,6].includes(head[25]) &&
      x.length>64 && atob(x.slice(-16)).endsWith('IEND\xaeB\x60\x82');
  }catch{return false;}
}
function description(x:unknown,maxLength:number):x is string{
  return typeof x==='string'&&Array.from(x).length<=maxLength&&!/[\u0000-\u0009\u000b-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(x);
}

function positive(x:unknown):x is number {
  return typeof x==='number' && Number.isInteger(x) && x>0 && x<=2147483647;
}

// Copy only the fields specific to this action. Ownership, role and author
// are established in PostgreSQL from the verified identity.
function forumArgs(action:string, data:Record<string,unknown>) {
  const {topic,parent,before,text,image,id,clientId,stars,anime,title}=data;
  const args:Record<string,unknown>={};
  if (action==='publish'||action==='discuss') {
    if(typeof topic!=='string'||!(/^(feed|a\/[1-9]\d{0,7}(\/[1-9]\d{0,4})?|p\/[1-9]\d{0,9})$/.test(topic)) ||
        (topic.startsWith('p/')&&!positive(Number(topic.slice(2))))) return null;
    args.topic=topic;
    if(parent!==undefined){
      if(topic==='feed'||!positive(parent))return null;
      args.parent=parent;
    }
  }
  if((action==='discuss'||action==='reports') && before!==undefined){
    if(!positive(before))return null;
    args.before=before;
  }
  if(action==='publish'){
    if(typeof text!=='string'||!description(text,1500)||!text.trim()||
       typeof clientId!=='string'||!/^[A-Za-z0-9_-]{32}$/.test(clientId))return null;
    args.text=text.trim();args.clientId=clientId;
    if(image!==undefined){
      if(topic!=='feed'||typeof image!=='string'||!image.startsWith('png:')||!artwork(image,false,true))return null;
      args.image=image.slice(4);
    }
  }
  if(['report','withdraw','resolve'].includes(action)){
    if(!positive(id))return null;
    args.id=id;
  }
  if(action==='rate'){
    if(!positive(anime)||anime>99999999||!label(title,130)||title.includes('://')||
       typeof stars!=='number'||!Number.isInteger(stars)||stars<0||stars>5)return null;
    args.anime=anime;args.title=title.trim();args.stars=stars;
  }
  return args;
}

// Never relay player URLs, cover headers, room information, local paths or
// client-provided timestamps. Only the public catalog ID may become a link.
function playbackArgs(action:string,{target,session,item}:Record<string,unknown>){
  if(action==='activity_read'){
    return typeof target==='string' && /^[A-F0-9]{12}$/.test(target)?{target}:null;
  }
  if(typeof session!=='string'||!/^[A-Za-z0-9_-]{32}$/.test(session))return null;
  if(action!=='activity_start')return {session};
  if(!item||typeof item!=='object'||Array.isArray(item))return null;
  const {kind,title,id,artist,episode,season}=item as Record<string,unknown>;
  const text=(x:unknown,n:number):x is string=>label(x,n)&&
    !/(:\/\/|www\.|\\|^\/|[?&]\w+=|^(?:file|data|magnet|content):)/i.test(x.trim());
  if((kind!=='anime'&&kind!=='music')||!text(title,120))return null;
  const clean:Record<string,unknown>={kind,title:title.trim()};
  if(id!==undefined){
    if(!positive(id)||(kind==='anime'&&id>99999999))return null;
    clean.id=id;
  }
  if(kind==='anime'){
    if(episode!==undefined){
      if(typeof episode!=='string'||!/^\d{1,5}(\.\d{1,3})?$/.test(episode))return null;
      clean.episode=episode;
    }
    if(season!==undefined){
      if(!positive(season)||season>999)return null;
      clean.season=season;
    }
  }else if(artist!==undefined){
    if(!text(artist,90))return null;
    clean.artist=artist.trim();
  }
  return {session,item:clean};
}

export async function input(value:unknown,user?:string){
  if(!value || typeof value!=='object' || Array.isArray(value))return null;
  const {file,kind,clientId,ids,stamp,v,alias:handle,bio,avatar,cover,discoverable,favorites,favoriteIds,version,slot,message,action,token,device,revision,sealed,ticket,id,name,color,show,room,target,label:deviceName}=value as Record<string,unknown>;
  if(typeof action!=='string'||(!social.has(action)&&!managed.has(action)&&!forum.has(action)))return null;
  if(user && !social.has(action)&&!forum.has(action))return null;
  if(!user && (!proof(token)||!proof(device))) return null;
  if(playbacks.has(action)){
    if(v!==2)return null;
    const params=playbackArgs(action,value as Record<string,unknown>);
    if(!params)return null;
    return {rpc:'eri_activity',body:{p_action:action,p_handle:await digest(user?'oauth:'+user:'vault-v2:'+token),
      p_device:user?null:await digest('device:'+device),p_args:params}};
  }
  if(attachments.has(action)){
    if(v!==2 || typeof target!=='string' || !/^[A-F0-9]{12}$/.test(target))return null;
    const params:Record<string,unknown>={target};
    if(action==='share_extension'){
      if(typeof clientId!=='string'||!/^[A-Za-z0-9_-]{32}$/.test(clientId)||
         typeof message!=='string'||message.length>1000||
         !/^ERIEXT1:file:[0-9a-f]{64}:[A-Za-z0-9_-]+={0,2}$/.test(message)||
         typeof file!=='string'||file.length>699052||file.length%4!==0||
         !/^[A-Za-z0-9+/]+={0,2}$/.test(file)||atob(file).length>524288)return null;
      Object.assign(params,{clientId,message,file});
    }else{
      if(typeof id!=='number'||!Number.isSafeInteger(id)||id<1)return null;
      params.id=id;
    }
    return {rpc:'eri_chat_extension',body:{p_action:action,p_handle:await digest(user?'oauth:'+user:'vault-v2:'+token),
      p_device:user?null:await digest('device:'+device),p_args:params}};
  }
  if(forum.has(action)){
    if(v!==2)return null;
    const params=forumArgs(action,value as Record<string,unknown>);
    if(!params)return null;
    return {rpc:'eri_forum',body:{p_action:action,p_handle:await digest(user?'oauth:'+user:'vault-v2:'+token),
      p_device:user?null:await digest('device:'+device),p_args:params}};
  }
  const args:Record<string,unknown>={};
  if(['create','read','write','erase'].includes(action)){
    if(typeof revision!=='number'|| !Number.isSafeInteger(revision)||revision<0||
      (action==='create' && revision!==0)||(['erase','write'].includes(action)&&revision<1))return null;
    args.revision=revision;
  }
  if(['create','write'].includes(action)){
    if(typeof sealed!=='string'||sealed.length<40||sealed.length>max||sealed.length%4!==0||
      !/^[A-Za-z0-9+/]+={0,2}$/.test(sealed))return null;
    args.sealed=sealed;
  }
  if(['create','enroll','rename'].includes(action)){
    if(!label(deviceName,40))return null;
    args.label=deviceName.trim();
  }
  if(['ticket','enroll'].includes(action)){
    if(!proof(ticket))return null;
    args.ticket=await digest('pair:'+ticket);
  }
  if(action==='revoke'){
    if(typeof id!=='string'||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(id))return null;
    args.id=id;
  }
  if(action==='enable'){
    if(!label(name,32)||typeof color!=='number'||!Number.isInteger(color)||color<0||color>5)return null;
    args.name=name.trim();args.color=color;
  }
  if(action==='visible'){
    if(typeof show!=='boolean')return null;
    args.show=show;
  }
  const extended=['profile','picture','edit','chat','send','seen'].includes(action);
  if(extended && v!==2)return null;
  if(action==='remove'){
    if(kind!=='sent' && kind!=='received' && kind!=='friend')return null;
    args.kind=kind;
  }
  if(action==='seen'){
    if(!Array.isArray(ids)||!ids.length||ids.length>100||!ids.every(x=>Number.isSafeInteger(x)&&x>0))return null;
    args.ids=ids;
  }
  if(action==='chat' && stamp!==undefined){
    if(typeof stamp!=='string'||!/^\d{1,3}(-\d{1,19}){0,2}$/.test(stamp))return null;
    args.stamp=stamp;
  }
  if(action==='edit'){
    if(typeof revision!=='number'||!Number.isSafeInteger(revision)||revision<0)return null;
    args.revision=revision;
    if(!label(name,32)||!alias(handle)||!description(bio,200)||typeof discoverable!=='boolean'||
      !Array.isArray(favorites)||favorites.length>8||!favorites.every(s=>label(s,90)))return null;
    if(avatar!==undefined){if(!artwork(avatar,true))return null;args.avatar=avatar;}
    if(cover!==undefined){if(!artwork(cover,false))return null;args.cover=cover;}
    args.name=name.trim();args.alias=handle;args.bio=bio.trim();args.discoverable=discoverable;
    const titles=[...new Set(favorites.map(s=>s.trim()))];
    // Only public numeric anime references, never provider URLs or headers.
    // The existing jsonb list keeps ordering and the eight-item limit.
    if(favoriteIds!==undefined){
      if(!Array.isArray(favoriteIds)||favoriteIds.length!==titles.length||titles.length!==favorites.length||
        !favoriteIds.every(n=>n===null||(positive(n)&&n<=99999999)))return null;
      args.favorites=titles.map((title,i)=>favoriteIds[i]===null?title:{title,id:favoriteIds[i]});
    }else args.favorites=titles;
  }
  if(action==='picture'){
    if((slot!=='avatar'&&slot!=='cover')||typeof version!=='string'||!/^[a-f0-9]{32}$/.test(version))return null;
    args.slot=slot;args.version=version;
  }
  if(action==='send'){
    // Older builds omitted the retry key. New clients reuse it until delivery.
    if(clientId!==undefined){
      if(typeof clientId!=='string'||!/^[A-Za-z0-9_-]{32}$/.test(clientId))return null;
      args.clientId=clientId;
    }
    if(!description(message,1000)||!message.trim()||message.trim().startsWith("ERIEXT1:file:"))return null;
    args.message=message.trim();
  }
  if(['request','accept','remove','invite','dismiss','profile','picture','chat','send','seen'].includes(action)){
    if(typeof target!=='string'||(!/^[A-F0-9]{12}$/.test(target)&&
       !(v===2 && ['request','profile'].includes(action) && target.startsWith('@') && alias(target.slice(1)))))return null;
    args.target=target;
  }
  if(action==='invite'||action==='dismiss'){
    if(typeof room!=='string'||!/^[A-Za-z0-9_-]{32}$/.test(room))return null;
    args.room=room;
  }
  return {rpc:social.has(action)?(v===2?'eri_community':'eri_social_action'):'eri_devices',body:{
    p_action:action,p_handle:await digest(user?'oauth:'+user:'vault-v2:'+token),
    p_device:user?null:await digest('device:'+device),p_args:args}};
}
// Responses retain the string list expected by existing v2 clients. Older
// rows without references need no migration. Never expose unrecognized fields.
export function profileFavorites(result:unknown){
  if(!result||typeof result!=='object'||Array.isArray(result))return result;
  const root=result as Record<string,unknown>;
  const card=root.profile&&typeof root.profile==='object'?root.profile as Record<string,unknown>:root;
  if(!Array.isArray(card.favorites))return result;
  const titles:string[]=[],refs:(number|null)[]=[];
  for(const item of card.favorites.slice(0,8)){
    const title=typeof item==='string'?item:item?.title;
    if(!label(title,90))continue;
    titles.push(title);
    refs.push(positive(item?.id)&&item.id<=99999999?item.id:null);
  }
  card.favorites=titles;
  if(refs.some(id=>id!==null))card.favoriteIds=refs;
  else delete card.favoriteIds;
  return root;
}

const headers={'cache-control':'no-store'};
function reply(status:string,code=200){return Response.json({status},{headers,status:code});}
export async function handle(req:Request){
  if(req.method!=='POST'||!req.body)return reply('invalid',405);
  if(Number(req.headers.get('content-length'))>max+1024)return reply('size',413);
  try{
    const env=(k:string)=>Deno.env.get(k)??'';
    const pub=req.headers.get('apikey');
    if(!pub||!Object.values(JSON.parse(env('SUPABASE_PUBLISHABLE_KEYS'))).includes(pub))return reply('denied',401);
    const reader=req.body.getReader(),decoder=new TextDecoder();
    let bytes=0,raw='';
    while(true){
      const part=await reader.read();if(part.done)break;
      bytes+=part.value.length;if(bytes>max+1024){await reader.cancel();return reply('size',413);}
      raw+=decoder.decode(part.value,{stream:true});
    }
    const url=env('SUPABASE_URL');
    const auth=req.headers.get('Authorization');
    let user;
    if(auth){
      const checked=await fetch(url+'/auth/v1/user',{headers:{apikey:pub,Authorization:auth},redirect:'error',signal:AbortSignal.timeout(5000)});
      if(checked.status===429)return reply('slow');
      if(!checked.ok)return reply(checked.status>=500?'offline':'login');
      const account=await checked.json();
      if(!account.id||account.is_anonymous||!account.identities?.some((x:{provider:string})=>['google','discord'].includes(x.provider)))return reply('login');
      user=account.id;
    }
    let args;
    try{args=await input(JSON.parse(raw+decoder.decode()),user);}catch{return reply('invalid');}
    if(!args)return reply('invalid');
    const key=JSON.parse(env('SUPABASE_SECRET_KEYS')).default;
    if(!key)return reply('offline',503);
    const result=await fetch(url+'/rest/v1/rpc/'+args.rpc,{method:'POST',redirect:'error',
      headers:{apikey:key,'Content-Type':'application/json'},body:JSON.stringify(args.body),signal:AbortSignal.timeout(7500)});
    if(!result.ok)return reply('offline',503);
    const data=await result.json();
    return Response.json(args.rpc==='eri_community'?profileFavorites(data):data,{headers});
  }catch{return reply('offline',503);}
}
if(typeof Deno!=='undefined')Deno.serve(handle);
