// Device credentials, OAuth sessions and pairing tickets never reach Postgres
// as plaintext. This endpoint accepts only public app keys and authenticates
// each operation using a device proof or a Supabase-verified social account.
const max=2097152;
const social=new Set(['enable','list','away','visible','delete_card','request','accept','remove','invite','dismiss']);
const managed=new Set(['create','read','write','erase','ticket','enroll','revoke','rename','unlink','devices']);
const proof=(x:unknown):x is string=>typeof x==='string' && /^[A-Za-z0-9_-]{43}$/.test(x);
function label(x:unknown,len:number):x is string{
  return typeof x==='string' && !!x.trim() && Array.from(x).length<=len && !/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(x);
}
async function digest(value:string) {
  const b=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(value));
  return Array.from(new Uint8Array(b),x=>x.toString(16).padStart(2,'0')).join('');
}
export async function input(value:unknown,user?:string){
  if(!value || typeof value!=='object' || Array.isArray(value))return null;
  const {action,token,device,revision,sealed,ticket,id,name,color,show,room,target,label:deviceName}=value as Record<string,unknown>;
  if(typeof action!=='string'||(!social.has(action)&&!managed.has(action)))return null;
  if(user && !social.has(action))return null;
  if(!user && (!proof(token)||!proof(device))) return null;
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
  if(['request','accept','remove','invite','dismiss'].includes(action)){
    if(typeof target!=='string'||!/^[A-F0-9]{12}$/.test(target))return null;
    args.target=target;
  }
  if(action==='invite'){
    if(typeof room!=='string'||!/^[A-Za-z0-9_-]{32}$/.test(room))return null;
    args.room=room;
  }
  return {rpc:social.has(action)?'eri_social_action':'eri_devices',body:{
    p_action:action,p_handle:await digest(user?'oauth:'+user:'vault-v2:'+token),
    p_device:user?null:await digest('device:'+device),p_args:args}};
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
      if(!checked.ok)return reply('login');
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
    return Response.json(await result.json(),{headers});
  }catch{return reply('offline',503);}
}
if(typeof Deno!=='undefined')Deno.serve(handle);
