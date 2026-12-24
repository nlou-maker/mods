'use strict';

const COLORS = ['#ef4444', '#f97316', '#eab308', '#22c55e', '#14b8a6', '#3b82f6', '#8b5cf6', '#ec4899', '#64748b'];
const CONTROLS = {
  volume_up: ['Volume up', '🔊'], volume_down: ['Volume down', '🔉'], mute: ['Mute', '🔇'],
  mission_control: ['Mission Control', '🪟'], sleep_display: ['Sleep display', '🌙'],
};
const TYPES = [['app', 'App'], ['shortcut', 'Shortcut'], ['link', 'Link'], ['system', 'Mac control']];
const DEFAULT_EMOJI = { shortcut: '⚡️', link: '🔗', system: '⚙️' };
const SIZES = { s: '112px', m: '150px', l: '200px' };

const S = { status: null, board: null, page: 0, editing: false, saving: false, apps: null, shortcuts: null };

// ---------- helpers ----------
const $ = (sel) => document.querySelector(sel);
const fill = (el, ...kids) => el.replaceChildren(...kids.flat(Infinity).filter((k) => k != null && k !== false));
const uid = () => Math.random().toString(36).slice(2, 10);
const safeColor = (c) => (/^#[0-9a-f]{6}$/i.test(c || '') ? c : null);

function h(tag, attrs = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'class') el.className = v;
    else if (k === 'style') el.style.cssText = v;
    else el.setAttribute(k, v);
  }
  for (const kid of kids.flat(Infinity)) {
    if (kid != null && kid !== false) el.append(kid instanceof Node ? kid : String(kid));
  }
  return el;
}

async function api(path, body) {
  const opts = { headers: { 'X-Switchboard': '1' } };
  if (body !== undefined) {
    opts.method = 'POST';
    opts.headers['Content-Type'] = 'application/json';
    opts.body = JSON.stringify(body);
  }
  const res = await fetch(path, opts);
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw Object.assign(new Error(data.error || `Error ${res.status}`), { status: res.status });
  return data;
}

let toastTimer;
function toast(msg, bad = false) {
  const el = $('#toast');
  el.textContent = msg;
  el.classList.toggle('bad', bad);
  el.classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.remove('show'), 1900);
}

function show(which) {
  $('#boardScreen').hidden = which !== 'board';
  $('#pair').hidden = which !== 'pair';
  $('#offline').hidden = which !== 'offline';
}

function setOnline(on) {
  $('#status').classList.toggle('on', on);
  $('#status').classList.toggle('off', !on);
  $('#macName').textContent = on ? (S.status?.mac || 'Mac') : 'Not connected';
}

// ---------- start-up, pairing, sync ----------
let retryTimer;
function offline() {
  setOnline(false);
  if (!S.board) show('offline');
  clearTimeout(retryTimer);
  retryTimer = setTimeout(boot, 4000);
}

async function boot() {
  clearTimeout(retryTimer);
  try {
    S.status = await api('/api/status');
    if (!S.status.paired) {
      show('pair');
      const code = new URLSearchParams(location.search).get('code');
      if (code) { $('#pairCode').value = code; pair(code); } else $('#pairCode').focus();
      return;
    }
    S.board = await api('/api/board');
  } catch {
    return offline();
  }
  show('board');
  setOnline(true);
  render();
}

async function pair(code) {
  $('#pairErr').textContent = '';
  const ua = navigator.userAgent;
  const device = /Android/.test(ua) ? 'Android tablet' : navigator.maxTouchPoints > 1 && /Mac|iPad/.test(ua) ? 'iPad' : 'Tablet';
  try {
    await api('/api/pair', { code, device });
    history.replaceState(null, '', location.pathname);
    boot();
  } catch (e) {
    $('#pairErr').textContent = e.status === 403
      ? 'That code didn’t match. Check the Switchboard window on your Mac.'
      : 'Can’t reach your Mac. Is Switchboard running?';
    $('#pairCode').select();
  }
}

async function sync() {
  if (document.hidden || !S.board || S.saving || $('#sheet').open) return;
  try {
    const board = await api('/api/board');
    if (JSON.stringify(board) !== JSON.stringify(S.board)) { S.board = board; render(); }
    setOnline(true);
  } catch (e) {
    if (e.status === 401) boot(); else offline();
  }
}

async function save() {
  S.saving = true;
  render();
  try { await api('/api/board', S.board); } catch (e) { toast(`Couldn’t save: ${e.message}`, true); }
  S.saving = false;
}

// ---------- board ----------
function render() {
  const pages = S.board.pages;
  S.page = Math.max(0, Math.min(S.page, pages.length - 1));
  document.body.classList.toggle('editing', S.editing);
  document.documentElement.style.setProperty('--tile', SIZES[S.board.tileSize] || SIZES.m);
  $('#editBtn').textContent = S.editing ? 'Done' : 'Edit';
  $('#editBtn').classList.toggle('primary', S.editing);
  $('#connectBtn').hidden = !S.status.local || S.editing;
  $('#sizes').hidden = !S.editing;
  for (const b of $('#sizes').children) b.setAttribute('aria-pressed', String(b.dataset.size === (S.board.tileSize || 'm')));

  fill($('#tabs'),
    ...pages.map((p, i) => h('button', {
      class: 'tab', role: 'tab', type: 'button', 'aria-selected': String(i === S.page),
      onclick: () => { if (S.editing && i === S.page) openPageSheet(i); else { S.page = i; render(); } },
    }, p.name || `Page ${i + 1}`)),
    S.editing && h('button', { class: 'tab add', type: 'button', 'aria-label': 'Add page', onclick: addPage }, '+'),
  );

  const tiles = pages[S.page].tiles;
  fill($('#grid'),
    ...tiles.map(tileEl),
    S.editing && h('button', { class: 'tile add', type: 'button', 'aria-label': 'Add tile', onclick: () => openEditor(null) }, '+'),
    !tiles.length && !S.editing && h('p', { class: 'empty' }, 'This page is empty. Tap Edit, then + to add a tile.'),
  );
}

function letter(text) {
  return h('span', { class: 'letter', 'aria-hidden': 'true' }, (text || '?').trim().charAt(0).toUpperCase());
}

function appIcon(path, label) {
  const img = h('img', { src: `/api/icon?path=${encodeURIComponent(path)}`, alt: '', draggable: 'false', loading: 'lazy' });
  img.addEventListener('error', () => img.replaceWith(letter(label)));
  return img;
}

function iconFor(t) {
  if (t.type === 'app' && !t.emoji) return appIcon(t.target, t.label);
  return h('span', { 'aria-hidden': 'true' }, t.emoji || DEFAULT_EMOJI[t.type] || '•');
}

function tileEl(t) {
  const color = safeColor(t.color);
  const el = h('button', {
    class: `tile${color ? ' colored' : ''}`, type: 'button', style: color ? `--c:${color}` : null,
    'aria-label': S.editing ? `Edit ${t.label}` : t.label,
    onclick: () => (S.editing ? openEditor(t) : run(t, el)),
  },
  h('span', { class: 'icon' }, iconFor(t)),
  h('span', { class: 'label' }, t.label || ''),
  S.editing && h('span', { class: 'badge', 'aria-hidden': 'true' }, '✎'));
  return el;
}

function flash(el, cls) {
  el.classList.remove('ok', 'fail');
  void el.offsetWidth; // restart the animation
  el.classList.add(cls);
}

async function run(t, el) {
  navigator.vibrate?.(10);
  try {
    await api('/api/run', { type: t.type, target: t.target });
    flash(el, 'ok');
    toast({ app: `Opened ${t.label}`, shortcut: `Running “${t.label}”`, link: `Opened ${t.label}`, system: t.label }[t.type]);
  } catch (e) {
    flash(el, 'fail');
    if (!e.status) return offline();
    if (e.status === 401) return boot();
    toast(`Couldn’t do that: ${e.message}`, true);
  }
}

// ---------- sheets ----------
function sheet(title, body, foot) {
  const d = $('#sheet');
  fill(d,
    h('div', { class: 'sheet-head' },
      h('h2', {}, title),
      h('button', { class: 'icon-btn', type: 'button', 'aria-label': 'Close', onclick: () => d.close() }, '✕')),
    h('div', { class: 'sheet-body' }, body),
    h('div', { class: 'sheet-foot' }, foot),
  );
  if (!d.open) d.showModal();
}
const closeSheet = () => $('#sheet').close();
const field = (label, ...controls) => h('div', { class: 'field' }, h('div', { class: 'field-label' }, label), ...controls);

function pickList(items, selected, onPick) {
  const list = h('div', { class: 'list' });
  for (const it of items) {
    const b = h('button', { type: 'button', 'aria-pressed': String(it.key === selected) },
      h('span', { class: 'li-icon' }, it.icon), h('span', {}, it.label));
    b.addEventListener('click', () => {
      for (const x of list.children) x.setAttribute('aria-pressed', 'false');
      b.setAttribute('aria-pressed', 'true');
      onPick(it);
    });
    list.append(b);
  }
  requestAnimationFrame(() => { // show the current choice without scrolling the whole sheet
    const sel = list.querySelector('[aria-pressed="true"]');
    if (sel) list.scrollTop = sel.offsetTop - list.clientHeight / 2 + sel.offsetHeight / 2;
  });
  return list;
}

function autoLabel(d) {
  if (d.type === 'app') return d.target.split('/').pop().replace(/\.app$/, '');
  if (d.type === 'system') return CONTROLS[d.target]?.[0] || 'Control';
  if (d.type === 'link') { try { return new URL(d.target).hostname.replace(/^www\./, ''); } catch { return 'Link'; } }
  return d.target;
}

function openEditor(tile) {
  const isNew = !tile;
  const d = tile ? { ...tile } : { id: uid(), type: 'app', label: '', target: '' };
  const fromPage = S.page;
  let toPage = S.page;
  let pos = isNew ? S.board.pages[S.page].tiles.length : S.board.pages[S.page].tiles.findIndex((t) => t.id === d.id);
  let labelTouched = !isNew && tile.label !== autoLabel(tile); // a custom label survives type changes

  const labelIn = h('input', { class: 'input', maxlength: '40', placeholder: 'Shown under the icon', 'aria-label': 'Label' });
  labelIn.value = d.label;
  labelIn.addEventListener('input', () => { d.label = labelIn.value; labelTouched = !!labelIn.value; });
  const setTarget = (target, label) => {
    d.target = target;
    if (!labelTouched) { d.label = label ?? autoLabel(d); labelIn.value = d.label; }
  };

  const emojiIn = h('input', { class: 'input emoji-input', maxlength: '4', 'aria-label': 'Emoji icon' });
  emojiIn.value = d.emoji || '';
  emojiIn.addEventListener('input', () => { d.emoji = emojiIn.value.trim() || undefined; });

  const typeBox = h('div');
  const pickerBox = h('div');
  const swatchBox = h('div', { class: 'swatches' });
  const posBox = h('div');

  const drawType = () => fill(typeBox, field('Type',
    h('div', { class: 'seg', role: 'group', 'aria-label': 'Tile type' }, TYPES.map(([k, l]) => h('button', {
      type: 'button', 'aria-pressed': String(d.type === k),
      onclick: () => {
        if (d.type === k) return;
        Object.assign(d, { type: k, target: '', emoji: undefined });
        emojiIn.value = '';
        if (!labelTouched) { d.label = ''; labelIn.value = ''; }
        drawType(); drawPicker();
      },
    }, l)))));

  const drawPicker = () => {
    emojiIn.placeholder = d.type === 'app' ? '' : DEFAULT_EMOJI[d.type];
    if (d.type === 'app') {
      const search = h('input', { class: 'input', type: 'search', placeholder: 'Search apps on your Mac', 'aria-label': 'Search apps' });
      const listBox = h('div', {}, h('p', { class: 'hint' }, 'Loading apps…'));
      const drawList = () => {
        if (!S.apps) return;
        const q = search.value.trim().toLowerCase();
        const apps = S.apps.filter((a) => a.name.toLowerCase().includes(q));
        fill(listBox, apps.length
          ? pickList(apps.map((a) => ({ key: a.path, label: a.name, icon: appIcon(a.path, a.name) })), d.target, (it) => setTarget(it.key, it.label))
          : h('p', { class: 'hint' }, 'No matching apps.'));
      };
      search.addEventListener('input', drawList);
      fill(pickerBox, field('App', search, listBox));
      if (S.apps) drawList();
      else api('/api/apps').then((a) => { S.apps = a; drawList(); }).catch(() => fill(listBox, h('p', { class: 'hint' }, 'Couldn’t load apps.')));
    } else if (d.type === 'shortcut') {
      const nameIn = h('input', { class: 'input', placeholder: 'Exact shortcut name', 'aria-label': 'Shortcut name' });
      nameIn.value = d.target;
      nameIn.addEventListener('input', () => setTarget(nameIn.value.trim()));
      const listBox = h('div', {}, h('p', { class: 'hint' }, 'Loading your shortcuts…'));
      const drawList = () => fill(listBox, S.shortcuts.length
        ? pickList(S.shortcuts.map((n) => ({ key: n, label: n, icon: '⚡️' })), d.target, (it) => { nameIn.value = it.key; setTarget(it.key); })
        : h('p', { class: 'hint' }, 'No shortcuts found. Make one in the Shortcuts app on your Mac, or type its name above.'));
      fill(pickerBox, field('Shortcut (from the Shortcuts app on your Mac)', nameIn, listBox));
      if (S.shortcuts) drawList();
      else api('/api/shortcuts').then((s) => { S.shortcuts = s; drawList(); }).catch(() => fill(listBox));
    } else if (d.type === 'link') {
      const urlIn = h('input', { class: 'input', type: 'url', inputmode: 'url', autocapitalize: 'off', placeholder: 'https://…', 'aria-label': 'Link' });
      urlIn.value = d.target;
      urlIn.addEventListener('input', () => setTarget(urlIn.value.trim()));
      fill(pickerBox, field('Link', urlIn,
        h('p', { class: 'hint' }, 'A website, or an app link like notion:// or spotify:. It opens on your Mac.')));
    } else {
      fill(pickerBox, field('Control', pickList(
        Object.entries(CONTROLS).map(([k, [l, e]]) => ({ key: k, label: l, icon: e })), d.target,
        (it) => { setTarget(it.key, it.label); if (!d.emoji) { d.emoji = CONTROLS[it.key][1]; emojiIn.value = d.emoji; } })));
    }
  };

  const drawSwatches = () => fill(swatchBox,
    h('button', { type: 'button', class: 'swatch none', 'aria-label': 'No color', 'aria-pressed': String(!d.color), onclick: () => { delete d.color; drawSwatches(); } }),
    COLORS.map((c) => h('button', {
      type: 'button', class: 'swatch', style: `background:${c}`, 'aria-label': `Color ${c}`,
      'aria-pressed': String(d.color === c), onclick: () => { d.color = c; drawSwatches(); },
    })));

  const drawPos = () => {
    const count = S.board.pages[toPage].tiles.length + (isNew || toPage !== fromPage ? 1 : 0);
    pos = Math.max(0, Math.min(pos, count - 1));
    fill(posBox,
      S.board.pages.length > 1 && field('Page', (() => {
        const sel = h('select', { class: 'input', 'aria-label': 'Page' },
          S.board.pages.map((p, i) => h('option', { value: String(i), selected: i === toPage ? '' : null }, p.name)));
        sel.addEventListener('change', () => { toPage = +sel.value; pos = Infinity; drawPos(); });
        return sel;
      })()),
      count > 1 && field('Position', h('div', { class: 'row' },
        h('button', { type: 'button', class: 'btn', 'aria-label': 'Move earlier', disabled: pos === 0 ? '' : null, onclick: () => { pos--; drawPos(); } }, '←'),
        h('span', { class: 'pos' }, `${pos + 1} of ${count}`),
        h('button', { type: 'button', class: 'btn', 'aria-label': 'Move later', disabled: pos === count - 1 ? '' : null, onclick: () => { pos++; drawPos(); } }, '→'))),
    );
  };

  const commit = () => {
    if (!d.target) return toast({ app: 'Pick an app', shortcut: 'Pick or type a shortcut', link: 'Type a link', system: 'Pick a control' }[d.type], true);
    if (d.type === 'link' && !/^[a-z][a-z0-9+.-]*:/i.test(d.target)) d.target = `https://${d.target}`;
    d.label = (d.label || '').trim() || autoLabel(d);
    const tileOut = { id: d.id, type: d.type, label: d.label, target: d.target };
    if (d.emoji) tileOut.emoji = d.emoji;
    if (safeColor(d.color)) tileOut.color = d.color;
    const from = S.board.pages[fromPage].tiles;
    if (!isNew) from.splice(from.findIndex((t) => t.id === d.id), 1);
    S.board.pages[toPage].tiles.splice(pos, 0, tileOut);
    S.page = toPage;
    closeSheet();
    save();
  };

  const remove = () => {
    const from = S.board.pages[fromPage].tiles;
    from.splice(from.findIndex((t) => t.id === d.id), 1);
    closeSheet();
    save();
    toast(`Removed ${d.label}`);
  };

  drawType(); drawPicker(); drawSwatches(); drawPos();
  sheet(isNew ? 'New tile' : 'Edit tile',
    [typeBox, pickerBox, field('Label', labelIn), field('Icon (an emoji; leave empty for the default)', emojiIn), field('Color', swatchBox), posBox],
    [
      !isNew && h('button', { class: 'btn danger', type: 'button', onclick: remove }, 'Delete'),
      h('span', { class: 'spacer' }),
      h('button', { class: 'btn', type: 'button', onclick: closeSheet }, 'Cancel'),
      h('button', { class: 'btn primary', type: 'button', onclick: commit }, isNew ? 'Add' : 'Save'),
    ]);
}

function addPage() {
  S.board.pages.push({ id: uid(), name: `Page ${S.board.pages.length + 1}`, tiles: [] });
  S.page = S.board.pages.length - 1;
  save();
  openPageSheet(S.page);
}

function openPageSheet(i) {
  const page = S.board.pages[i];
  const nameIn = h('input', { class: 'input', maxlength: '30', 'aria-label': 'Page name' });
  nameIn.value = page.name;
  const done = () => { page.name = nameIn.value.trim() || page.name; closeSheet(); save(); };
  nameIn.addEventListener('keydown', (e) => { if (e.key === 'Enter') done(); });
  sheet('Page', [field('Name', nameIn)], [
    S.board.pages.length > 1 && h('button', {
      class: 'btn danger', type: 'button',
      onclick: () => {
        if (!confirm(`Delete “${page.name}” and its ${page.tiles.length} tile(s)?`)) return;
        S.board.pages.splice(i, 1);
        S.page = Math.max(0, i - 1);
        closeSheet();
        save();
      },
    }, 'Delete page'),
    h('span', { class: 'spacer' }),
    h('button', { class: 'btn', type: 'button', onclick: closeSheet }, 'Cancel'),
    h('button', { class: 'btn primary', type: 'button', onclick: done }, 'Save'),
  ]);
}

async function openConnectSheet() {
  let st;
  try { st = await api('/api/status'); } catch { return offline(); }
  sheet('Connect a tablet', [
    h('ol', { class: 'steps' },
      h('li', {}, 'Put the tablet on the same Wi‑Fi as this Mac.'),
      h('li', {}, 'In the tablet’s browser (Safari or Chrome), go to:',
        h('div', { class: 'addrs' }, st.addresses.length ? st.addresses.map((a) => h('code', {}, a)) : h('code', {}, 'This Mac’s IP address, port 8484'))),
      h('li', {}, 'Type this code:', h('div', { class: 'code' }, st.pairCode)),
      h('li', {}, 'Optional: tap Share → Add to Home Screen. It then opens full screen, like an app.')),
  ], [h('span', { class: 'spacer' }), h('button', { class: 'btn primary', type: 'button', onclick: closeSheet }, 'Done')]);
}

// ---------- wiring ----------
$('#editBtn').addEventListener('click', () => { S.editing = !S.editing; render(); });
$('#connectBtn').addEventListener('click', openConnectSheet);
$('#retryBtn').addEventListener('click', boot);
$('#sizes').addEventListener('click', (e) => {
  const size = e.target.closest('button')?.dataset.size;
  if (size && size !== S.board.tileSize) { S.board.tileSize = size; save(); }
});
$('#sheet').addEventListener('click', (e) => { if (e.target === e.currentTarget) closeSheet(); });
$('#pairForm').addEventListener('submit', (e) => { e.preventDefault(); pair($('#pairCode').value.trim()); });
$('#pairCode').addEventListener('input', (e) => {
  e.target.value = e.target.value.replace(/\D/g, '').slice(0, 6);
  if (e.target.value.length === 6) pair(e.target.value);
});

// Swipe left/right to change page on a tablet.
let touchStart = null;
$('#main').addEventListener('touchstart', (e) => {
  touchStart = e.touches.length === 1 ? [e.touches[0].clientX, e.touches[0].clientY] : null;
}, { passive: true });
$('#main').addEventListener('touchend', (e) => {
  if (!touchStart || S.editing || !S.board) return;
  const t = e.changedTouches[0];
  const dx = t.clientX - touchStart[0];
  const dy = t.clientY - touchStart[1];
  touchStart = null;
  if (Math.abs(dx) < 70 || Math.abs(dx) < 2 * Math.abs(dy)) return;
  const next = S.page + (dx < 0 ? 1 : -1);
  if (next >= 0 && next < S.board.pages.length) { S.page = next; render(); }
});

// Keep both screens in step when the board is edited on the other device.
setInterval(sync, 5000);
document.addEventListener('visibilitychange', sync);

boot();
