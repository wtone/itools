const releases = 'https://github.com/wtone/itools/releases';

function toolLink(id, page) {
  // A shared link must not expose a local preview path or query parameters.
  const base = page.protocol === 'https:' ? page.origin + page.pathname : 'https://wtone.github.io/itools/';
  return base + '#tool-' + id;
}

function originalScreenshot(url) {
  return url.replace(/\.webp$/, '.png');
}

function setupShare(tab, panel) {
  const share = document.querySelector('#tool-share').content.cloneNode(true);
  const copy = share.querySelector('.copy-tool');
  const input = share.querySelector('input');
  const url = toolLink(tab.id, location);
  const tip = share.querySelector('.share-tip');
  const caption = panel.querySelector('.caption');
  const message = caption.dataset.share;
  copy.title = '复制「' + tab.textContent + '」说明链接';
  bindCopy(copy, url);
  if (message) {
    tip.querySelector('p').textContent = message;
    bindCopy(tip.querySelector('.copy-tip'), message + ' → ' + url);
  } else {
    tip.remove();
  }
  caption.append(share);

  function bindCopy(button, text) {
    const label = button.querySelector('span');
    const original = label.textContent;
    let reset;
    button.addEventListener('click', async () => {
      clearTimeout(reset);
      try {
        await navigator.clipboard.writeText(text);
        input.hidden = true;
        label.textContent = '已复制';
      } catch {
        label.textContent = '手动复制';
        input.value = text;
        input.hidden = false;
        input.select();
      }
      reset = setTimeout(() => { label.textContent = original; }, 2200);
    });
  }
}

function setupPreview() {
  const groups = [...document.querySelectorAll('.tool-tabs')];
  const tabs = [...document.querySelectorAll('.tool-tabs [role=tab]')];
  const panelFor = tab => document.getElementById(tab.getAttribute('aria-controls'));
  const playTour = typeof setupTours === 'function' && setupTours();
  let timer;
  const cancelHover = () => clearTimeout(timer);
  document.addEventListener('keydown', cancelHover);
  document.addEventListener('pointerdown', cancelHover);
  window.addEventListener('blur', cancelHover);

  function onHover(element, delay, show) {
    let entered = false;
    // Real motion only: scrolling content under a stationary pointer should not switch views.
    element.addEventListener('pointermove', event => {
      if (entered || event.pointerType !== 'mouse' || event.buttons) return;
      entered = true;
      cancelHover();
      timer = setTimeout(show, delay);
    });
    element.addEventListener('pointerleave', () => {
      entered = false;
      cancelHover();
    });
  }

  function activate(target) {
    for (const tab of target.parentElement.children) {
      const selected = tab === target;
      tab.tabIndex = selected ? 0 : -1;
      tab.setAttribute('aria-selected', String(selected));
      panelFor(tab).hidden = !selected;
    }
    if (playTour && target.parentElement.id === 'tools') playTour(target.id, panelFor(target));
  }

  tabs.forEach(tab => {
    const controls = tab.parentElement;
    setupShare(tab, panelFor(tab));
    onHover(tab, 65, () => activate(tab));
    tab.addEventListener('click', () => {
      activate(tab);
      const hash = '#tool-' + tab.id;
      if (location.hash !== hash) history.pushState(null, '', hash);
    });
    tab.addEventListener('keydown', event => {
      const siblings = [...controls.children];
      const index = siblings.indexOf(tab);
      const columns = Number(getComputedStyle(controls).getPropertyValue('--columns'));
      const next = {
        ArrowLeft: index - 1, ArrowRight: index + 1,
        ArrowUp: index - columns, ArrowDown: index + columns,
        Home: 0, End: siblings.length - 1
      }[event.key];
      if (next === undefined) return;
      event.preventDefault();
      const target = siblings[(next + siblings.length) % siblings.length];
      target.focus();
      activate(target);
    });
  });
  for (const group of groups) {
    group.hidden = false;
    activate(group.firstElementChild);
  }

  const chapters = [...document.querySelectorAll('details[id]')];
  for (const chapter of chapters) {
    for (const link of document.querySelectorAll('a[href="#' + chapter.id + '"]')) {
      link.addEventListener('click', () => { chapter.open = true; });
    }
  }
  for (const link of document.querySelectorAll('#assets .button')) {
    link.addEventListener('click', event => {
      if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      const guide = document.querySelector('#install');
      guide.open = true;
      guide.scrollIntoView({block: 'start'});
    });
  }
  function followLink() {
    cancelHover();
    const chapter = chapters.find(item => location.hash === '#' + item.id);
    if (chapter) chapter.open = true;
    if (location.hash === '#features') activate(tabs[0]);
    const target = tabs.find(tab => location.hash === '#tool-' + tab.id);
    if (!target) return;
    activate(target);
    target.parentElement.scrollIntoView({behavior: 'instant'});
  }
  window.addEventListener('hashchange', followLink);
  document.querySelector('a[href="#tool-pin"]').addEventListener('click', event => {
    if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    // Reveal the hidden anchor before the browser moves focus, even on a repeat visit.
    activate(document.getElementById('pin'));
  });
  followLink();

  for (const summary of document.querySelectorAll('#guide summary')) {
    const details = summary.parentElement;
    let openedAt = -Infinity;
    onHover(summary, 140, () => {
      if (details.open) return;
      details.open = true;
      openedAt = performance.now();
    });
    summary.addEventListener('pointerleave', () => { openedAt = -Infinity; });
    summary.addEventListener('click', event => {
      // One quick click after the hover should confirm the expansion, not undo it.
      if (event.detail && performance.now() - openedAt < 550) event.preventDefault();
      openedAt = -Infinity;
    });
  }

  const dialog = document.querySelector('dialog');
  if (!dialog.showModal) return;
  const status = dialog.querySelector('[role=status]');
  let pending;
  function clearPreview() {
    if (pending) {
      pending.onload = pending.onerror = null;
      pending.removeAttribute('src');
      pending = null;
    }
    dialog.querySelector('img')?.remove();
    status.textContent = '';
  }
  for (const stage of document.querySelectorAll('.stage, .instruction-shot, a[href^="./screenshots/"]')) {
    const image = stage.querySelector('img');
    if (image) stage.disabled = false;
    else stage.setAttribute('aria-haspopup', 'dialog');
    stage.addEventListener('click', event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      clearPreview();
      if (image?.naturalWidth) {
        const thumbnail = image.cloneNode();
        thumbnail.loading = 'eager';
        thumbnail.style.width = 86 * image.naturalWidth / image.naturalHeight + 'vh';
        thumbnail.style.height = 'auto';
        dialog.append(thumbnail);
      }
      status.textContent = '正在加载原图…';
      dialog.showModal();
      const full = new Image();
      pending = full;
      full.alt = image ? image.alt : stage.textContent.trim();
      full.onload = () => {
        pending = null;
        dialog.querySelector('img')?.remove();
        dialog.append(full);
        status.textContent = '';
      };
      full.onerror = () => {
        pending = null;
        status.textContent = '原图加载失败，请关闭后重试';
      };
      full.src = image ? originalScreenshot(image.src) : stage.href;
    });
  }
  dialog.addEventListener('click', event => {
    if (!event.target.matches('img')) dialog.close();
  });
  dialog.addEventListener('close', () => {
    if (!dialog.open) clearPreview();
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

function setupPinDemo() {
  const demo = document.querySelector('.pin-demo');
  const address = demo.querySelector('.demo-sheet p strong').textContent;
  const next = demo.querySelector('.demo-control button');
  const edge = demo.querySelector('.demo-edge');
  const message = demo.querySelector('[role=status]');
  const steps = {
    start: ['pinned', '行程单已置顶', '收纳到右侧'],
    pinned: ['stored', '悬停 1 可预览', '展开贴图'],
    stored: ['restored', '贴图已展开', '粘贴示例地址'],
    restored: ['end', '已粘贴「' + address + '」', '再试一次'],
    end: ['start', '地址已复制', '试试仅贴图']
  };
  function advance() {
    const [state, status, label] = steps[demo.dataset.state];
    demo.dataset.state = state;
    edge.hidden = state !== 'stored';
    message.textContent = status;
    next.textContent = label;
  }
  next.addEventListener('click', advance);
  edge.addEventListener('click', () => {
    advance();
    next.focus({preventScroll: true});
  });
}

if (typeof document !== 'undefined') {
  setupPinDemo();
  setupPreview();
  showDownloads();
}
