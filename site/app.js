const releases = 'https://github.com/wtone/itools/releases';

function setupPreview() {
  const controls = document.querySelector('#tools');
  const tabs = [...controls.querySelectorAll('button')];
  const panel = document.querySelector('#preview');
  const title = panel.querySelector('h3');
  const [first, second] = panel.querySelectorAll('p');
  const link = panel.querySelector('a');
  const label = link.querySelector('span');
  const screen = panel.querySelector('img');
  const sections = {
    overview: [title.textContent, first.textContent, second.textContent, label.textContent, 'docs/QUICK_START.md',
      'overview-current', screen.alt],
    capture: ['长页面，一次截全', '按 ⌥⇧4 框选区域，按 Tab 切到长截图，再向下滚动。中途可以暂停标注，继续滚动后按空格把长图贴到屏幕上。',
      '录制操作演示时，可选择主屏幕或指定区域。按 ⌃⌥S 停止并保存，还能裁剪视频或导出 GIF。',
      '截图与贴图操作', 'docs/CAPTURE-WORKFLOW.md', 'region-scroll-tab', '长截图选区、滚动提示和标注工具栏'],
    clipboard: ['把刚才复制的找回来', '开启「记录剪贴板」后，按 ⌥⌘V 查找复制过的内容。悬停筛选文字、图片或文件，点爱心收藏常用记录。',
      '单击卡片即可复制，列表留在原位。把鼠标移到图片上按空格，就能贴到屏幕上继续对照。',
      '剪贴板与快捷短语', 'docs/SHORTCUTS.md#独立剪贴板', 'clipboard-horizontal', '剪贴板浮动面板中的文字、图片和文件记录'],
    windows: ['给两个窗口各留一半', '在「窗口与效率」里悬停布局按钮，预览窗口位置。点击应用布局，放错了可以撤回。',
      '也可以按 ⌃⌥← 或 ⌃⌥→ 把窗口移到屏幕两侧。按 ⌃⌥↑ 最大化，按 ⌃⌥↓ 恢复原布局。',
      '窗口布局快捷键', 'docs/SHORTCUTS.md#默认按键', 'utilities', '窗口布局中的左右分屏、四分之一屏和还原按钮'],
    quick: ['常用开关就在手边', '按 ⌃⌥Space 打开快捷面板，切换深色模式、临时防止自动休眠或锁定屏幕。点「编辑」调整入口和顺序。',
      '在「系统状态」里，选择需要常驻菜单栏的 CPU、内存、磁盘和网速等指标。',
      '自定义快捷面板', 'docs/QUICK_PANEL.md', 'menu-shortcuts', '菜单栏快捷面板与已绑定的按键提示'],
    settings: ['按习惯调整工具', '在设置页悬停右侧目录，快速定位到对应分区。开机自启动、Dock 图标和界面主题都在「启动与外观」中。',
      '在「功能模块」中决定哪些工具随时可用。按 ⌥⌘/ 查找操作，录入喜欢的快捷键。',
      '启动与外观设置', 'docs/LOGIN_ITEMS.md', 'settings-navigation', '设置页右侧目录、开机自启动与 Dock 图标开关']
  };

  function activate(tab) {
    for (const item of tabs) {
      item.tabIndex = item === tab ? 0 : -1;
      item.setAttribute('aria-selected', String(item === tab));
    }
    panel.setAttribute('aria-labelledby', tab.id);
    const [heading, line1, line2, action, path, name, alt] = sections[tab.id];
    title.textContent = heading;
    first.textContent = line1;
    second.textContent = line2;
    label.textContent = action;
    link.href = 'https://github.com/wtone/itools/blob/master/' + path;
    screen.src = './screenshots/' + name + '.png';
    screen.alt = alt;
    if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
      panel.animate([{opacity: .45, transform: 'translateY(5px)'}, {opacity: 1, transform: 'none'}], 220);
    }
  }

  tabs.forEach((tab, index) => {
    tab.addEventListener('click', () => activate(tab));
    tab.addEventListener('keydown', event => {
      const next = {ArrowLeft: index - 1, ArrowRight: index + 1, Home: 0, End: tabs.length - 1}[event.key];
      if (next === undefined) return;
      event.preventDefault();
      const target = tabs[(next + tabs.length) % tabs.length];
      target.focus();
      activate(target);
    });
  });
  controls.hidden = false;

  const dialog = document.querySelector('dialog');
  if (!dialog.showModal) return;
  panel.querySelector('button').hidden = false;
  panel.querySelector('.stage').addEventListener('click', () => {
    dialog.querySelector('img').src = screen.src;
    dialog.querySelector('img').alt = screen.alt;
    dialog.showModal();
  });
  dialog.addEventListener('click', event => {
    if (event.target !== dialog.querySelector('img')) dialog.close();
  });
}

function assetsFor(release) {
  const tag = release?.tag_name;
  if (typeof tag !== 'string' || !/^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(tag) ||
      release.draft !== false || release.prerelease !== false || !Array.isArray(release.assets)) return null;
  const version = tag.slice(1);
  const urls = {};
  for (const key of ['arm64', 'x86_64', 'checksums']) {
    const name = key === 'checksums' ? 'SHA256SUMS.txt' : 'iTools-' + version + '-' + key + '.dmg';
    const expected = releases + '/download/' + tag + '/' + name;
    const found = release.assets.filter(asset => asset?.name === name);
    if (found.length !== 1 || found[0].state !== 'uploaded' || !(found[0].size > 0) ||
        found[0].browser_download_url !== expected) return null;
    urls[key] = expected;
  }
  return urls;
}

async function macChip(data) {
  // Safari can report Intel on Apple Silicon. Never infer the chip from the user agent string.
  if (data?.platform !== 'macOS' || !data.getHighEntropyValues) return null;
  try {
    const {architecture} = await data.getHighEntropyValues(['architecture']);
    if (architecture === 'arm') return 'arm64';
    if (architecture === 'x86') return 'x86_64';
  } catch { /* Keep both manual choices when the browser withholds the architecture. */ }
  return null;
}

async function showDownloads() {
  const status = document.querySelector('#release-status');
  const page = document.querySelector('#release-page');
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 7000);
  try {
    const res = await fetch('https://api.github.com/repos/wtone/itools/releases/latest', {
      signal: controller.signal, credentials: 'omit', redirect: 'error'
    });
    if (res.status === 404) {
      status.textContent = '首个正式版尚未发布';
      return;
    }
    if (!res.ok) throw new Error('Release API unavailable');
    const release = await res.json();
    const urls = assetsFor(release);
    if (!urls) {
      status.textContent = '安装包或校验文件暂不可用';
      return;
    }
    for (const [id, url] of Object.entries(urls)) document.getElementById(id).href = url;
    const date = new Date(release.published_at || '');
    const published = Number.isFinite(date.getTime()) ? ' · ' + date.toLocaleDateString('zh-CN', {dateStyle:'long'}) : '';
    status.textContent = '最新正式版 ' + release.tag_name + published;
    document.querySelector('#notes').href = releases + '/tag/' + release.tag_name;
    page.hidden = true;
    document.querySelector('#history').hidden = false;
    document.querySelector('#assets').hidden = false;
    const chip = await macChip(navigator.userAgentData);
    if (chip) {
      document.getElementById(chip).classList.add('matched');
      document.querySelector('#chip-hint').textContent = '根据浏览器信息，推荐下载 ' + (chip === 'arm64' ? 'Apple 芯片版。' : 'Intel 版。');
    }
  } catch {
    status.textContent = '暂时无法获取最新版本，请到 GitHub 查看';
  } finally {
    clearTimeout(timer);
  }
}

if (typeof document !== 'undefined') {
  setupPreview();
  showDownloads();
}
