const assert = require('node:assert/strict');
const {test} = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const policy = fs.readFileSync(path.join(__dirname, '../store/episode_web_policy.h'), 'utf8');
const controls = new vm.Script(policy.match(/char kControls\[\] = R"JS\((.*?)\)JS";/s)[1]);

function page() {
  const clicked = [];
  const buttons = ['true', 'false'].map((state, i) => ({
    state, clientWidth: 90, clientHeight: 32, closest: () => null,
    getAttribute(key) { return key === 'aria-selected' ? this.state : null; },
    click() { clicked.push(i); },
  }));
  const groups = [{querySelectorAll(selector) {
    assert.equal(selector, 'button[type="button"][data-server]');
    return buttons;
  }}];
  const window = {};
  window.top = window;
  const location = {protocol:'https:'};
  const run = controls.runInNewContext({window, location, getComputedStyle: () => ({visibility:'visible'}),
    document: {querySelectorAll: () => groups}});
  return {run, buttons, groups, clicked, window, location};
}

test('samples use page-local numeric slots without clicking or sending server names', () => {
  const {run, clicked} = page();
  const sample = [1280,720,400,15000,1,0];
  assert.deepEqual([...run(0, [])], [7,2,13,12288]);
  assert.deepEqual([...run(0, [-1])], [7,3,13,12288]);
  assert.deepEqual([...run(0, sample)], [7,4,13,12288,...sample]);
  assert.deepEqual(clicked, []);
  for (const id of [1, 12, 13, 15, 22]) assert.equal(run(id), false);
  assert.equal(run(14), true);
  assert.deepEqual(clicked, [1]);
});

test('missing or ambiguous server controls preserve ordinary HTML video samples', () => {
  for (const change of [
    p => p.groups.pop(), p => p.groups.push({}), p => p.buttons[0].state = 'false',
    p => p.buttons[1].state = 'true', p => p.window.top = {}, p => p.location.protocol = 'http:',
  ]) {
    const p = page();
    change(p);
    assert.deepEqual([...p.run(0, [-1])], [-1]);
    assert.equal(p.run(14), false);
    assert.deepEqual(p.clicked, []);
  }
});

test('inactive, hidden and form controls are never offered or activated', () => {
  for (const invalid of [{disabled:true}, {form:{}}, {closest:() => ({})}, {clientWidth:0}, {state:null}]) {
    const p = page();
    Object.assign(p.buttons[1], invalid);
    assert.deepEqual([...p.run(0, [])], [7,2,13,4096]);
    assert.equal(p.run(14), false);
    assert.deepEqual(p.clicked, []);
  }
});
