const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const read = file => fs.readFileSync(require.resolve('../' + file), 'utf8');
const html = read('index.html');
const {tourArt, tourScenes} = vm.runInNewContext(read('tours.js') + '\n({tourArt, tourScenes})');

test('Six primary tabs have matching demos, step instructions and zoomable examples', () => {
  const primary = html.split('id="tools"')[1].split('</div>')[0];
  const keys = [...primary.matchAll(/role="tab" id="(\w+)"/g)].map(match => match[1]);
  assert.deepEqual(keys, ['capture', 'record', 'clipboard', 'files', 'windows', 'monitor']);
  assert.deepEqual(Object.keys(tourScenes), keys);
  assert.match(html, /src="\.\/tours\.js"[\s\S]*src="\.\/app\.js"/);
  for (const key of keys) {
    const panel = html.split('id="' + key + '-panel"')[1].split('</section>')[0].split('role="tabpanel"')[0];
    assert.equal(panel.match(/<li><b>.+?<\/b><span>.+?<\/span><\/li>/g).length, 3, key);
    assert.equal(panel.match(/class="stage"/g).length, 3, key);
    assert.equal(panel.match(/<figcaption>/g).length, 3, key);
  }
});

test('Every animation renders independently with local, unique SVG definitions', () => {
  for (const [key, draw] of Object.entries(tourScenes)) {
    const scene = tourArt + draw();
    assert.match(scene, /<animateTransform /, key);
    assert.doesNotMatch(scene, /undefined|NaN|https?:/, key);
    const ids = [...scene.matchAll(/ id="([^"]+)"/g)].map(match => match[1]);
    assert.equal(new Set(ids).size, ids.length, key);
    for (const [, ref] of scene.matchAll(/(?:href="#|url\(#)([\w-]+)/g)) {
      assert.ok(ids.includes(ref), key + ' is missing #' + ref);
    }
  }
});
