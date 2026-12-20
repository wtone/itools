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

test('Published version, downloads and notes all come from the same stable release', async () => {
  const context = browser();
  const elements = Object.fromEntries(['release-status', 'release-page', 'assets', 'arm64', 'x86_64', 'notes', 'checksums', 'history', 'chip-hint']
    .map(id => [id, {hidden: id === 'assets' || id === 'history'}]));
  context.document = {querySelector: id => elements[id.slice(1)], getElementById: id => elements[id]};
  elements.arm64.classList = {add: name => { elements.arm64.highlight = name; }};
  context.navigator = {userAgentData: {platform: 'macOS', getHighEntropyValues: async () => ({architecture: 'arm'})}};
  context.fetch = async url => {
    assert.equal(url, 'https://api.github.com/repos/wtone/itools/releases/latest');
    return {ok: true, json: async () => release};
  };
  await context.showDownloads();
  assert.equal(elements.assets.hidden, false);
  assert.equal(elements['release-page'].hidden, true);
  assert.equal(elements.history.hidden, false);
  assert.equal(elements.arm64.highlight, 'matched');
  assert.match(elements['chip-hint'].textContent, /推荐下载 Apple 芯片版/);
  assert.match(elements['release-status'].textContent, /^最新正式版 v1\.2\.3/);
  assert.equal(elements.notes.href, 'https://github.com/wtone/itools/releases/tag/v1.2.3');
  for (const [id, url] of Object.entries(context.assetsFor(release))) assert.equal(elements[id].href, url);
});

test('Missing checksums, releases and API failures retain the GitHub fallback without broken download links', async () => {
  for (const status of [200, 404, 403, 503, 0]) {
    const context = browser();
    const elements = {'#release-status': {}, '#assets': {hidden: true}, '#release-page': {hidden: false}};
    context.document = {querySelector: id => elements[id]};
    context.fetch = async () => {
      if (!status) throw new Error('Offline');
      if (status === 200) return {ok: true, json: async () => ({...release, assets: release.assets.slice(0, 2)})};
      return {ok: false, status};
    };
    await context.showDownloads();
    assert.equal(elements['#assets'].hidden, true);
    assert.equal(elements['#release-page'].hidden, false);
    assert.match(elements['#release-status'].textContent, status === 200 ? /校验文件暂不可用/ : /无法获取/);
  }
});

test('Chinese chip and checksum instructions stay outside the release-dependent blocks, and updates explain how to quit', () => {
  const html = fs.readFileSync(require.resolve('../index.html'), 'utf8');
  const permanent = html.split('id="release-page"')[1].split('</div>').slice(1).join('</div>').split('</section>')[0];
  const install = html.split('<details id="install">')[1].split('</details>')[0];
  const update = html.split('<details id="update">')[1].split('</details>')[0];
  for (const block of [permanent, install]) {
    assert.match(block, /M 系列选 arm64，Intel 选 x86_64/);
    assert.match(block, /docs\/PERMISSIONS\.md#核对下载文件/);
  }
  assert.match(permanent, /href="#install"/);
  assert.match(install, /SHA256SUMS\.txt/);
  assert.match(update, /打开安装包[\s\S]*关闭主窗口.*右键点击菜单栏的「i」或监控数字.*退出 iTools.*应用程序.*替换/);
});
