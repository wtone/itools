const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const site = name => fs.readFileSync(require.resolve('../' + name), 'utf8');
const {toolLink, originalScreenshot} = vm.runInNewContext(site('app.js') + '\n({toolLink, originalScreenshot})');

test('Download section links to install, privacy and English instructions without the release API', () => {
  const html = site('index.html');
  const intro = html.split('class="showcase"')[0].split('id="release-page"')[1].split('</div>').slice(1).join('');
  for (const id of ['install', 'privacy', 'english']) {
    assert.ok(intro.includes('href="#' + id + '"'));
    const guide = html.split('<details id="' + id + '"')[1].split('</details>')[0];
    for (const text of id === 'privacy' ? ['⌘V', 'Captures/', 'Google', '退出 iTools'] : ['⌥⇧4', '仅贴图']) {
      assert.ok(guide.includes(text));
    }
  }
});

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

test('Only three tutorials offer task descriptions, alongside plain links and a manual copy fallback', async () => {
  const html = site('index.html');
  const template = html.split('<template id="tool-share">')[1].split('</template>')[0];
  assert.match(template, /class="copy-tool"[\s\S]*class="copy-tip"[\s\S]*href="#install"/);
  const tasks = {capture: /向下滚动接成长图/, pin: /仅贴图.*文字照样粘/, clipboard: /找回上次复制的图片/};
  const context = {location: new URL('file:///Users/example/preview/index.html?private=1#install'),
    setTimeout: action => action(), clearTimeout() {}};
  const setupShare = vm.runInNewContext(site('app.js') + '\nsetupShare', context);
  function button(textContent) {
    const label = {textContent};
    return {querySelector: () => label, addEventListener(name, action) { this[name] = action; }};
  }
  for (const [, id] of html.matchAll(/role="tab" id="([^"]+)"/g)) {
    const panel = html.split('id="' + id + '-panel"')[1].split('role="tabpanel"')[0];
    const message = panel.match(/class="caption" data-share="([^"]+)"/)?.[1];
    const copy = button('复制链接'), withTip = button('复制短句和链接'), preview = {};
    const input = {hidden: true, select() { this.selected = true; }};
    const tip = {querySelector: key => key === 'p' ? preview : withTip, remove() { this.removed = true; }};
    const parts = {'.copy-tool': copy, '.share-tip': tip, input};
    const share = {querySelector: key => parts[key]};
    context.document = {querySelector: () => ({content: {cloneNode: () => share}})};
    const writes = [];
    context.navigator = {clipboard: {writeText: async text => writes.push(text)}};
    const caption = {dataset: {share: message}, append(node) { assert.equal(node, share); }};
    setupShare({id, textContent: id}, {querySelector: () => caption});
    const url = 'https://wtone.github.io/itools/#tool-' + id;
    await copy.click();
    assert.deepEqual(writes, [url]);
    if (!tasks[id]) {
      assert.equal(tip.removed, true);
      continue;
    }
    assert.match(message, tasks[id]);
    assert.equal(preview.textContent, message);
    const full = message + ' → ' + url;
    await withTip.click();
    assert.deepEqual(writes, [url, full]);
    context.navigator = {};
    for (const [control, text] of [[withTip, full], [copy, url]]) {
      input.selected = false;
      await control.click();
      assert.equal(input.hidden, false);
      assert.equal(input.selected, true);
      assert.equal(input.value, text);
    }
  }
});

test('The hero and README lead to the same address exercise with a way back to downloads', () => {
  const html = site('index.html');
  const hero = html.split('id="releases"')[1].split('class="downloads"')[0];
  const pin = html.split('id="pin-panel"')[1].split('role="tabpanel"')[0];
  const readme = site('../README.md').split('## 下载与更新')[0];
  assert.match(hero, /行程单.*地址.*href="#tool-pin".*仅贴图/);
  assert.ok(readme.includes(toolLink('pin', new URL('https://wtone.github.io/itools/'))));
  assert.match(pin, /id="tool-pin"[^>]*tabindex="-1"/);
  assert.match(pin, /不读写你的剪贴板。<a href="#releases">返回下载区/);

  const address = pin.match(/示例剪贴板\s*<strong>([^<]+)<\/strong>/)[1];
  const button = {addEventListener(name, action) { this[name] = action; }};
  const status = {};
  const parts = {
    '.demo-sheet p strong': {textContent: address},
    '.demo-control button': button,
    '.demo-edge': {...button},
    '[role=status]': status
  };
  const demo = {dataset: {state: 'start'}, querySelector: key => parts[key]};
  const context = {};
  const setupPinDemo = vm.runInNewContext(site('app.js') + '\nsetupPinDemo', context);
  context.document = {querySelector: () => demo};
  setupPinDemo();
  for (const state of ['pinned', 'stored', 'restored', 'end']) {
    button.click();
    assert.equal(demo.dataset.state, state);
  }
  assert.equal(status.textContent, '已粘贴「' + address + '」');
  button.click();
  assert.equal(demo.dataset.state, 'start');
  assert.equal(status.textContent, '地址已复制');
});

test('Recording and pin links explain audio, trim timing and translation in the active panel', () => {
  const html = site('index.html');
  const record = html.split('id="record-panel"')[1].split('role="tabpanel"')[0];
  const pin = html.split('id="pin-panel"')[1].split('role="tabpanel"')[0];
  assert.match(record, /录系统声音需要配置虚拟音频输入/);
  assert.match(record, /录应用窗口需要 macOS 12\.3/);
  assert.doesNotMatch(record, /精确到一帧|逐帧查看/);
  assert.match(record, /aria-label="放大「用方向键微调选段」界面" aria-describedby="trim-step"/);
  assert.match(record, /<b>用方向键微调选段<\/b><span id="trim-step">.*标称帧率.*30 fps.*0\.033 秒.*可变帧率/);
  assert.match(pin, /本机翻译需 macOS 15 及以上.*下载相应语言包.*离线翻译/);
  assert.match(pin, /只提取文字无需语言包.*Google 翻译并确认后.*发给 Google/);
});

test('Screenshots and linked repository instructions exist at the referenced paths', () => {
  const html = site('index.html');
  const repo = path.resolve(__dirname, '../..');
  for (const [, ref] of html.matchAll(/(?:href|src)="([^"]+)"/g)) {
    if (ref.startsWith('#')) {
      assert.ok(html.includes('id="' + ref.slice(1) + '"'), ref);
    } else if (ref.startsWith('./screenshots/')) {
      assert.match(ref, /^\.\/screenshots\/[\w-]+\.(webp|png)$/);
      const original = originalScreenshot(ref);
      assert.match(original, /\.png$/);
      assert.ok(fs.statSync(path.join(repo, 'docs', original)).size > 0, ref);
    } else if (ref.startsWith('https://github.com/wtone/itools/blob/master/') || ref.startsWith('https://github.com/wtone/itools#')) {
      const [file, section] = ref.replace(/^https:\/\/github\.com\/wtone\/itools(?:\/blob\/master\/)?/, '').split('#');
      const source = fs.readFileSync(path.join(repo, file || 'README.md'), 'utf8');
      if (section) {
        const anchors = [...source.matchAll(/^#+ (.+)$/gm)].map(([, title]) =>
          title.toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu, '').replaceAll(' ', '-'));
        assert.ok(anchors.includes(section), ref);
      }
    }
  }
});

test('Gallery and installation images use lazy thumbnails and keep PNGs for explicit zoom', () => {
  const html = site('index.html');
  const images = [...html.matchAll(/<img [^>]*src="(\.\/screenshots\/[^"]+)"[^>]*>/g)];
  assert.equal(images.length, 25);
  for (const [tag, src] of images) {
    assert.match(tag, /loading="lazy"/);
    assert.match(src, /\.webp$/);
    assert.equal(originalScreenshot(src), src.replace('.webp', '.png'));
  }
  assert.doesNotMatch(html, /(?:src|srcset)="[^"]*\.png/);
  const openPanels = [...html.matchAll(/<div class="lesson"[^>]*>/g)].filter(([tag]) => !tag.includes('hidden'));
  assert.equal(openPanels.length, 1);
  assert.match(openPanels[0][0], /id="capture-panel"/);
});

test('First launch help covers both dialogs and task-specific permissions', () => {
  const html = site('index.html');
  const install = html.split('<details id="install">')[1].split('</details>')[0];
  assert.ok(html.split('<section class="start wrap"')[0].includes('href="#permissions"'));
  assert.match(install, /完成[\s\S]*隐私与安全性[\s\S]*仍要打开[\s\S]*再次确认打开/);
  assert.match(install, /已损坏.*停止安装/);
  const permissions = html.split('<details id="permissions">')[1].split('</section>')[0];
  for (const text of ['仅系统录音', '继续框选截图', '辅助功能', '麦克风', '访达扩展', '自动化']) {
    assert.ok(permissions.includes(text));
  }
});
