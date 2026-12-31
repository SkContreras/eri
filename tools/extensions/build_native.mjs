// node tools/extensions/build_native.mjs [--check]
// Edit native/*.js once. Each distributed script remains self-contained.
import {readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {Script} from 'node:vm';
const root=new URL('../../',import.meta.url);
const read=async file=>(await readFile(new URL(file,root),'utf8')).replaceAll('\r\n','\n');
const check=process.argv.includes('--check');
const index=JSON.parse(await read('index.json'));
const changes=[];
const marker=/^\/\/ <eri:([a-z]+)>\n[\s\S]*?^\/\/ <\/eri:\1>$/gm;
for (const record of [...index,{package:'eriopenanimation',type:'bangumi'}]) {
  if (!/^[a-z0-9][a-z0-9._-]{0,99}$/i.test(record.package) || record.package.includes('..'))
    throw Error('Paquete no válido');
  const file='extensions/'+record.package+'.js';
  const before=await read(file);
  let script=before;
  if (record.type==='bangumi') {
    const blocks=[...before.matchAll(marker)];
    if (!blocks.length || blocks.length!==before.split('// <eri:').length-1) throw Error('Markers: '+file);
    for (const [block,key] of blocks) {
      const code=(await read('tools/extensions/native/'+key+'.js')).trimEnd();
      script=script.replace(block,()=> '// <eri:'+key+'>\n// Generado desde tools/extensions/native/'+key+'.js\n'+code+'\n// </eri:'+key+'>');
    }
    new Script(script.replace('export default class extends Extension','class Reader extends Extension'),{filename:file});

  }
  if(record.package==='eriopenanimation') {
    if (before!==script) changes.push([file,script]);
    continue;
  }
  let sha256=createHash('sha256').update(script).digest('hex');
  let version=script.match(/@version\s+(\S+)/)[1];
  if (sha256!==record.sha256 && version===record.version) {
    if(!/^v\d+\.\d+\.\d+$/.test(version)) throw Error('Incrementa @version en '+file);
    version=version.replace(/\d+$/,n=>String(Number(n)+1));
    script=script.replace(/(@version\s+)\S+/,(_,prefix)=>prefix+version);
    sha256=createHash('sha256').update(script).digest('hex');
  }
  if (script!==before) changes.push([file,script]);
  Object.assign(record,{version,sha256});
}
const text=JSON.stringify(index,null,2)+'\n';
if (text!==await read('index.json')) changes.push(['index.json',text]);
if (check && changes.length) throw Error('Desactualizados: '+changes.map(([file])=>file).join(', '));
for(const [file,content] of changes) await writeFile(new URL(file,root),content);
console.log('Catálogo verificado. Archivos actualizados: '+changes.length);
