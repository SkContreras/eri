import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';

const source = readFileSync(new URL('./invite/invite.js',import.meta.url), 'utf8');
const code = 'ERI2.' + 'A'.repeat(32);
const origin = 'https://party.example.org';
function browser(fragment, denyClipboard=false) {
  const elements = new Map();
  const element = id => {
    if (!elements.has(id)) {
      elements.set(id, {
        value: '', textContent:'', hidden:false,
        addEventListener(type, fn) { this[type]=fn; },
        select(){this.selected=true;},
        querySelector(){return element('copy-label');},
      });
    }
    return elements.get(id);
  };
  let copied;
  const location = {origin,hash:'#'+fragment,pathname:'/'};
  runInNewContext(source,{
    document:{getElementById:element},
    window:{addEventListener(){}},
    location,
    history:{replaceState(_,__,url){assert.equal(url,'/');location.hash='';}},
    navigator:{clipboard:{async writeText(value){
      if(denyClipboard) throw new Error('unavailable');
      copied=value;
    }}}
  });
  return {element,location,copied:()=>copied};
}
test('invitation shows the code, removes the fragment and only copies on click',async()=>{
  const b=browser(code);
  assert.equal(b.location.hash,'');
  assert.equal(b.element('code').value,code);
  assert.equal(b.copied(),undefined);
  await b.element('copy').click();
  assert.equal(b.copied(),code);
});
test('rejects foreign links and accepts the complete Discord message',()=>{
  const {element}=browser('bad');
  assert.equal(element('invite').hidden,true);
  for (const message of ['https://other.example/#'+code,'Eri Watch Party · '+origin+'/#'+code]) {
    element('input').value=message;
    element('entry').submit({preventDefault(){}});
    assert.equal(element('invite').hidden,message.startsWith('https'));
  }
});
test('manual copy remains available when the clipboard is blocked',async()=>{
  const {element}=browser(code,true);
  await element('copy').click();
  assert.equal(element('code').selected,true);
});
