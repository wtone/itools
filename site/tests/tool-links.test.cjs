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
