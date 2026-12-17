const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const site = name => fs.readFileSync(require.resolve('../' + name), 'utf8');
const {toolLink} = vm.runInNewContext(site('app.js') + '\n({toolLink})');

test('Each tool links to its own instructions from local and hosted previews', () => {
  const html = site('index.html');
  const tabs = [...html.matchAll(/role="tab" id="([^"]+)" aria-controls="([^"]+)"/g)];
  const links = new Set();
  const base = 'https://wtone.github.io/itools/';
  for (const [, id, panel] of tabs) {
    assert.ok(html.includes('role="tabpanel" id="' + panel + '" aria-labelledby="' + id + '"'));
    const link = toolLink(id, new URL('file:///Users/example/preview/index.html#features'));
    assert.equal(link, base + '#tool-' + id);
    assert.equal(toolLink(id, new URL(base + '?ref=private#install')), link);
    links.add(link);
  }
  assert.equal(links.size, 12);
});
