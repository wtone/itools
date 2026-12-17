const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const script = new vm.Script(fs.readFileSync(require.resolve('../app.js'), 'utf8'));
const base = 'https://github.com/wtone/itools/releases/download/v1.2.3/';
const release = {
  tag_name: 'v1.2.3', draft: false, prerelease: false, published_at: '2026-01-05T00:00:00Z',
  assets: ['iTools-1.2.3-arm64.dmg', 'iTools-1.2.3-x86_64.dmg', 'SHA256SUMS.txt'].map(name => ({
    name, state: 'uploaded', size: 123, browser_download_url: base + name
  }))
};

function browser() {
  const context = vm.createContext({setTimeout, clearTimeout, AbortController});
  script.runInContext(context);
  return context;
}

test('Only matching stable version assets from wtone/itools are downloadable', () => {
  const {assetsFor} = browser();
  const urls = assetsFor(release);
  assert.equal(urls.arm64, base + 'iTools-1.2.3-arm64.dmg');
  assert.equal(urls.x86_64, base + 'iTools-1.2.3-x86_64.dmg');
  assert.equal(urls.checksums, base + 'SHA256SUMS.txt');
  const [arm, intel, checksum] = release.assets;
  for (const change of [
    {draft: true}, {prerelease: true}, {tag_name: 'v1.2.3-beta'}, {tag_name: 'v1.2.4'},
    {assets: [arm, intel]}, {assets: [arm, checksum]}, {assets: [arm, arm, intel, checksum]},
    {assets: [{...arm, state: 'starter'}, intel, checksum]},
    {assets: [arm, intel, {...checksum, browser_download_url: 'https://example.com/SHA256SUMS.txt'}]}
  ]) assert.equal(assetsFor({...release, ...change}), null);
});

test('Only explicit macOS architecture hints trigger a recommendation', async () => {
  const {macChip} = browser();
  const hint = architecture => ({platform: 'macOS', getHighEntropyValues: async () => ({architecture})});
  assert.equal(await macChip(hint('arm')), 'arm64');
  assert.equal(await macChip(hint('x86')), 'x86_64');
  assert.equal(await macChip({...hint('arm'), platform: 'Android'}), null);
  assert.equal(await macChip({platform: 'macOS', getHighEntropyValues: async () => {throw Error()}}), null);
  assert.equal(await macChip(undefined), null);
});

test('Missing releases and API failures retain the GitHub fallback without broken download links', async () => {
  for (const status of [404, 403, 503, 0]) {
    const context = browser();
    const elements = {'#release-status': {}, '#assets': {hidden: true}, '#release-page': {hidden: false}};
    context.document = {querySelector: id => elements[id]};
    context.fetch = async () => {
      if (!status) throw new Error('Offline');
      return {ok: false, status};
    };
    await context.showDownloads();
    assert.equal(elements['#assets'].hidden, true);
    assert.equal(elements['#release-page'].hidden, false);
    assert.match(elements['#release-status'].textContent, status === 404 ? /尚未发布/ : /无法获取/);
  }
});
