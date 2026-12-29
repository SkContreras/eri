const assert = require('node:assert/strict');
const {test} = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const {File} = require('node:buffer');

const source = fs.readFileSync(path.join(__dirname, '../linux/scene_search_web.cc'), 'utf8');
const [, body] = source.match(/char kAttach\[\] = R"JS\((.*?)\)JS";/s);
const attach = new vm.Script('(() => {' + body + '})()');
const png = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

function page({origin = 'https://iqdb.org', child = false, form = true} = {}) {
  const events = [];
  const input = {dispatchEvent(e) {events.push(e.type);}};
  const top = {};
  let reads = 0;
  const context = {
    top, self: child ? {} : top, location: {origin}, originAllowed: 'https://iqdb.org',
    document: {querySelector(selector) {
      assert.match(selector, /input\[type="file"\].*:enabled/);
      return form ? input : null;
    }},
    File, Event, payload: png.toString('base64'),
    atob(value) {reads++; return Buffer.from(value, 'base64').toString('latin1');},
    DataTransfer: class {
      files = [];
      items = {add: file => this.files.push(file)};
    },
  };
  return {run: () => attach.runInNewContext(context), events, input, reads: () => reads};
}

test('only an existing file field in the chosen top-level page receives the selected frame', async () => {
  const p = page();
  assert.equal(p.reads(), 0);
  assert.equal(p.run(), true);
  assert.equal(p.reads(), 1);
  assert.deepEqual(p.events, ['input', 'change']);
  assert.equal(p.input.files.length, 1);
  const file = p.input.files[0];
  assert.equal(file.type, 'image/png');
  assert.equal(file.name, 'frame.png');
  assert.deepEqual(Buffer.from(await file.arrayBuffer()), png);
});

test('missing form, changed origin, subframe and other services never read the payload', () => {
  for (const options of [
    {form:false}, {child:true}, {origin:'https://iqdb.org.example.net'},
    {origin:'https://saucenao.com'}, {origin:'http://iqdb.org'}, {origin:'null'},
  ]) {
    const p = page(options);
    assert.equal(p.run(), false);
    assert.equal(p.reads(), 0);
    assert.deepEqual(p.events, []);
    assert.equal(p.input.files, undefined);
  }
});
