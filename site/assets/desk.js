// The desk on the page: a sample panel that answers the app's own keys.
// It never reads the visitor's clipboard and never writes to it.
{
  const $ = (selector, root = document) => root.querySelector(selector), $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
  const words = JSON.parse($('#words').textContent), locale = document.documentElement.lang;
  const fine = matchMedia('(pointer: fine)').matches, mac = /Mac/.test(navigator.platform) && navigator.maxTouchPoints < 2;
  if (!fine) Object.assign(words.tasks, words.tap);
  const desk = $('.desk'), panel = $('.panel'), input = $('.find input'), list = $('.rows'), none = $('.none'), look = $('.look'), menu = $('.menu');
  const notice = $('.notice'), hints = $('.keys'), held = $('.held'), draft = $('.draft textarea'), files = $('.files'), menubar = $('.menubar button');
  const task = $('.tray p'), count = $('.count'), caps = $('.caps'), motifs = $$('.band button');
  const rows = [...list.children], kinds = $$('.kinds button');
  const fold = text => text.toLocaleLowerCase(locale), title = row => $('span', row).textContent;
  const order = ['search', 'pasteText', 'hold', 'slot', 'copy', 'pin', 'filter', 'preview', 'paste', 'remove', 'undo', 'open'];
  const learned = new Set();
  let kind = '', selected = rows[0], removed = [], copied = null, current = 'search', holding;

  // MARK: Teaching

  const isOpen = () => !panel.hidden;
  function show(id) {
    current = id;
    task.textContent = id ? words.tasks[id] : words.finished;
    caps.hidden = !id;
    if (id) { caps.innerHTML = ''; words.caps[id].forEach(cap => caps.append(Object.assign(document.createElement('kbd'), { textContent: cap }))); caps.setAttribute('aria-label', words.press.replace('%s', words.caps[id].join(' '))); }
    motifs.forEach(motif => motif.setAttribute('aria-current', String(motif.dataset.key === id)));
  }
  function next() { show(isOpen() || learned.size === order.length ? order.find(id => !learned.has(id)) : 'open'); }
  function learn(id) {
    if (!learned.has(id)) {
      learned.add(id);
      const motif = motifs.find(motif => motif.dataset.key === id);
      motif.classList.add('on'); $('.sr', motif).textContent = words.learned;
      count.textContent = learned.size + '/' + order.length;
    }
    next();
  }
  function say(text, isTip = false) { notice.textContent = text; notice.classList.toggle('tip', isTip); hints.hidden = Boolean(text); }
  // Like the app: something done without its key is followed by the key's name.
  function tip(id) { if (!learned.has(id)) say(words.tip.replace('%k', words.caps[id].join('')).replace('%s', words.names[id]), true); }

  // MARK: The list

  const visible = () => rows.filter(row => !row.hidden);
  function select(row) {
    selected = row;
    rows.forEach(other => other.setAttribute('aria-selected', String(other === row)));
    if (!row) return input.removeAttribute('aria-activedescendant');
    input.setAttribute('aria-activedescendant', row.id);
    // Only the list scrolls, never the page.
    const top = row.offsetTop;
    if (top < list.scrollTop + 6) list.scrollTop = top - 6;
    else if (top + row.offsetHeight > list.scrollTop + list.clientHeight - 6) list.scrollTop = top + row.offsetHeight - list.clientHeight + 6;
    if (!look.hidden) fillLook();
  }
  function filter(keep) {
    const query = fold(input.value).split(/\s+/).filter(Boolean);
    rows.forEach(row => {
      const text = fold(title(row) + ' ' + (row.dataset.inside ?? ''));
      row.hidden = removed.includes(row) || Boolean(kind && row.dataset.kind !== kind) || !query.every(word => text.includes(word));
    });
    const found = visible();
    list.hidden = !found.length; none.hidden = Boolean(found.length);
    select(keep && found.includes(keep) ? keep : found[0]);
    if (panel.classList.contains('numbered')) number(true);
  }
  function setKind(value) {
    kind = value; kinds.forEach(button => button.setAttribute('aria-pressed', String(button.dataset.kind === value)));
    filter();
  }
  function number(on) {
    panel.classList.toggle('numbered', on);
    held.hidden = !on; if (on) say(''); hints.hidden = on || Boolean(notice.textContent);
    $$('.slot', list).forEach(slot => slot.remove());
    rows.forEach(row => { $('small', row).hidden = false; });
    if (!on) return;
    visible().filter(row => row.offsetTop + row.offsetHeight / 2 > list.scrollTop).slice(0, 9).forEach((row, index) => {
      const slot = Object.assign(document.createElement('button'), { type: 'button', className: 'slot', textContent: '⌘' + (index + 1), tabIndex: -1 });
      slot.addEventListener('click', event => { event.stopPropagation(); useSlot(index); });
      $('small', row).hidden = true; row.append(slot);
    });
  }
  function slotRow(index) { return visible().filter(row => row.offsetTop + row.offsetHeight / 2 > list.scrollTop)[index]; }
  function useSlot(index) { const row = slotRow(index); if (row) { select(row); copyRow('slot'); } }

  // MARK: Commands

  const focus = field => { if (fine) field.focus({ preventScroll: true }); };
  function open() {
    if (!isOpen()) {
      panel.hidden = false; input.value = ''; say(''); setKind(''); list.scrollTop = 0;
      menubar.setAttribute('aria-expanded', 'true');
    }
    focus(input); next();
  }
  function close() {
    clearTimeout(holding); number(false); look.hidden = true; menu.hidden = true; panel.hidden = true;
    menubar.setAttribute('aria-expanded', 'false');
    focus(draft); next();
  }
  function insert(text) {
    const start = draft.selectionStart, before = draft.value.slice(0, start), gap = before && !/\s$/.test(before) ? ' ' : '';
    draft.setRangeText(gap + text, start, draft.selectionEnd, 'end');
    draft.scrollTop = draft.scrollHeight;
  }
  function put(row, asText) {
    if (row.dataset.kind !== 'image') return insert(title(row));
    if (asText) return insert(row.dataset.text ?? words.noText);
    const item = document.createElement('li');
    item.append($('.thumb', row).cloneNode(true), title(row)); files.replaceChildren(item);
  }
  // Closes the panel, then asks for the ⌘V that puts the copy in the message.
  function copyRow(id) {
    if (!selected) return;
    copied = selected; close(); if (id) learn(id);
    current = 'drop'; task.textContent = words.pasteNow.replace('%s', title(copied));
    caps.innerHTML = '<kbd>⌘</kbd><kbd>V</kbd>'; caps.setAttribute('aria-label', words.press.replace('%s', '⌘ V'));
  }
  const commands = {
    open,
    copy() { copyRow('copy'); },
    paste() { put(selected); close(); },
    pasteText() { put(selected, true); close(); },
    pin() {
      const mark = $('.pin', selected);
      if (mark) mark.remove();
      else $('small', selected).insertAdjacentHTML('beforebegin', '<svg class="pin" width="11" height="13" viewBox="0 0 11 13" fill="currentColor" role="img" aria-label="' + words.pinned + '"><path d="M3 0h5v1L7 2v3l3 3v1H6v4H5V9H1V8l3-3V2L3 1z"/></svg>');
      say(mark ? words.unpinned : words.pinned);
    },
    remove() {
      const found = visible(), after = found[found.indexOf(selected) + 1] ?? found[found.indexOf(selected) - 1];
      removed.push(selected); filter(after); say(words.removed);
    },
    undo() { const row = removed.pop(); if (row) { filter(row); select(row); say(words.restored); } },
    filter(step = 1) { const at = kinds.findIndex(button => button.dataset.kind === kind); say(''); setKind(kinds[(at + step + kinds.length) % kinds.length].dataset.kind); },
    preview() { look.hidden = !look.hidden; if (!look.hidden) fillLook(); },
    actions() { menu.hidden = !menu.hidden; if (menu.hidden) focus(input); else $('button', menu).focus({ preventScroll: true }); }
  };
  function fillLook() {
    if (!selected) { look.hidden = true; return; }
    look.replaceChildren($('.thumb svg', selected).cloneNode(true), Object.assign(document.createElement('p'), { textContent: selected.dataset.text ?? title(selected) }));
  }
  // Commands that need a row wait until there is one.
  function run(id, step) {
    if (id !== 'open' && id !== 'undo' && id !== 'filter' && !selected) return false;
    if (id === 'undo' && !removed.length) return false;
    const teaches = id !== 'pasteText' || Boolean(selected.dataset.text);
    say(''); commands[id](step);
    if (teaches && id !== 'actions' && id !== 'copy') learn(id);
    return true;
  }
  function drop() { if (copied) { put(copied); copied = null; next(); } }

  // MARK: Input

  const digits = event => /^Digit[1-9]$/.test(event.code) ? Number(event.code.slice(5)) - 1 : -1;
  function command(event) {
    const cmd = (event.metaKey || event.ctrlKey) && !event.altKey, plain = !event.metaKey && !event.ctrlKey && !event.altKey, key = event.key;
    if (key === 'Enter') return cmd ? (event.shiftKey ? 'pasteText' : 'paste') : plain && !event.shiftKey ? 'copy' : null;
    if (key === 'Tab' && plain) return 'filter';
    if (key === ' ' && plain && (!input.value || !look.hidden)) return 'preview';
    if (!cmd || event.shiftKey) return null;
    if (key === 'Backspace') return 'remove';
    return { p: 'pin', k: 'actions', z: input.value ? null : 'undo' }[key.toLowerCase()] ?? null;
  }
  input.addEventListener('input', () => { say(''); look.hidden = true; filter(); if (input.value && selected?.dataset.text) learn('search'); });
  // Tab changes the type, but someone who only tabs through the page is let through.
  let passing = false, tabbed = false;
  addEventListener('keydown', event => { tabbed = event.key === 'Tab'; }, true);
  addEventListener('pointerdown', () => { tabbed = passing = false; }, true);
  input.addEventListener('focus', () => { passing = tabbed; });
  input.addEventListener('keydown', event => {
    if (event.isComposing) return;
    if (event.key === 'Tab') { if (passing) return; } else if (event.key !== 'Shift') passing = false;
    clearTimeout(holding);
    if (event.key === 'Meta' || (event.key === 'Control' && !mac)) {
      if (!event.repeat) holding = setTimeout(() => { number(true); learn('hold'); }, 500);
      return;
    }
    const found = visible(), step = { ArrowDown: 1, ArrowUp: -1 }[event.key], slot = event.metaKey || event.ctrlKey ? digits(event) : -1;
    if (step && found.length) { say(''); select(found[Math.max(0, Math.min(found.length - 1, found.indexOf(selected) + step))]); if (panel.classList.contains('numbered')) number(true); }
    else if (slot >= 0) useSlot(slot);
    else if (event.key === 'Escape') {
      if (!look.hidden) look.hidden = true; else if (input.value) { input.value = ''; filter(); } else close();
    } else {
      const id = command(event);
      if (!id) return;
      if (!(event.repeat && id !== 'filter')) run(id, event.shiftKey ? -1 : 1);
    }
    event.preventDefault();
  });
  addEventListener('keyup', event => { if (event.key === 'Meta' || event.key === 'Control') { clearTimeout(holding); if (panel.classList.contains('numbered')) number(false); } });
  addEventListener('blur', () => { clearTimeout(holding); number(false); });
  addEventListener('keydown', event => {
    chord = event.ctrlKey && event.altKey;
    if (chord && ['KeyV', 'KeyH'].includes(event.code)) { event.preventDefault(); chord = false; isOpen() ? close() : run('open'); }
  });
  // A Heybe running on this Mac takes ⌃⌥V before the browser sees it. What is left
  // to notice is the page losing the keyboard while ⌃⌥ is down; ⌃⌥H then takes over.
  let chord = false;
  addEventListener('keyup', () => { chord = false; });
  addEventListener('blur', () => {
    if (!chord) return;
    chord = false; words.caps.open = ['⌃', '⌥', 'H'];
    $('kbd', motifs.find(motif => motif.dataset.key === 'open')).textContent = $('.chord').textContent = '⌃⌥H';
    if (!isOpen()) show('open');
    task.textContent = words.own;
  });
  list.addEventListener('scroll', () => { if (panel.classList.contains('numbered')) number(true); });
  rows.forEach(row => {
    row.addEventListener('click', () => { say(''); select(row); focus(input); });
    row.addEventListener('dblclick', () => { copyRow(); waiting = 'copy'; });
  });
  // The panel closes on a double click, so its tip waits for the next opening.
  let waiting = null;
  menubar.addEventListener('click', () => {
    if (isOpen()) return close();
    open(); tip(waiting ?? 'open'); waiting = null;
  });
  kinds.forEach(button => button.addEventListener('click', () => { setKind(button.dataset.kind); tip('filter'); focus(input); }));
  $('.hints button').addEventListener('click', () => commands.actions());
  $$('button', menu).forEach((button, index, all) => {
    button.addEventListener('click', () => {
      menu.hidden = true; const id = button.dataset.run;
      if (!selected) return;
      say(''); commands[id](); if (isOpen()) { focus(input); tip(id); } else waiting = id;
    });
    button.addEventListener('keydown', event => {
      const step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
      if (step) all[(index + step + all.length) % all.length].focus();
      else if (event.key === 'Escape') { menu.hidden = true; input.focus({ preventScroll: true }); }
      else return;
      event.preventDefault();
    });
  });
  // Only the sample copy is pasted. What the browser offers is not looked at.
  draft.addEventListener('paste', event => { if (copied) { event.preventDefault(); drop(); } });

  // The keys in the tray work for people without a Mac keyboard, or whose browser keeps a key for itself.
  const pass = rows.find(row => row.dataset.text);
  function prepare(id) {
    if (id === 'open') return;
    if (!isOpen()) open();
    menu.hidden = true;
    if (id === 'pasteText' && !selected?.dataset.text) { input.value = ''; removed = removed.filter(row => row !== pass); setKind(''); select(pass); }
    if (id !== 'filter' && id !== 'undo' && !selected) { input.value = ''; setKind(''); }
    if (id === 'undo' && !removed.length) commands.remove();
  }
  caps.addEventListener('click', () => {
    const id = current;
    if (id === 'drop') return drop();
    prepare(id);
    if (id === 'search') {
      input.value = ''; [...words.sample].forEach((letter, index) => setTimeout(() => { input.value += letter; input.dispatchEvent(new Event('input')); }, 110 * index));
      focus(input);
    } else if (id === 'hold') { number(true); learn('hold'); setTimeout(() => number(false), 6000); }
    else if (id === 'slot') useSlot(slotRow(1) ? 1 : 0);
    else run(id);
  });
  motifs.forEach(motif => motif.addEventListener('click', () => { if (!isOpen() && motif.dataset.key !== 'open') open(); show(motif.dataset.key); desk.previousElementSibling.scrollIntoView({ block: 'nearest' }); }));

  document.documentElement.classList.add('js');
  $(fine ? '.elsewhere' : '.bytap').hidden = fine && mac;
  input.disabled = false; draft.disabled = false; $$('.tray, .band p.goal').forEach(part => { part.hidden = false; });
  draft.setSelectionRange(draft.value.length, draft.value.length);
  filter(); next();
}
