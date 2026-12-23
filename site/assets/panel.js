// The panel on the page: sample rows, searched and moved through like the app.
// Nothing is read from or written to the visitor's clipboard.
const panel = document.querySelector('.panel');
const input = panel.querySelector('input'), list = panel.querySelector('.rows'), none = panel.querySelector('.none');
const notice = panel.querySelector('.notice'), hints = panel.querySelector('.keys');
const rows = [...list.children], kinds = [...panel.querySelectorAll('.kinds button')];
const fold = text => text.toLocaleLowerCase(document.documentElement.lang);
let kind = '', selected = rows[0];

const visible = () => rows.filter(row => !row.hidden);
function say(text) { notice.textContent = text; hints.hidden = Boolean(text); }
function select(row) {
  selected = row;
  rows.forEach(other => other.setAttribute('aria-selected', String(other === row)));
  if (!row) return input.removeAttribute('aria-activedescendant');
  input.setAttribute('aria-activedescendant', row.id);
  // Only the list scrolls, never the page.
  const top = row.offsetTop - list.offsetTop;
  if (top < list.scrollTop + 6) list.scrollTop = top - 6;
  else if (top + row.offsetHeight > list.scrollTop + list.clientHeight - 6) list.scrollTop = top + row.offsetHeight - list.clientHeight + 6;
}
function filter() {
  const words = fold(input.value).split(/\s+/).filter(Boolean);
  rows.forEach(row => {
    const text = fold(row.querySelector('span').textContent + ' ' + (row.dataset.inside ?? ''));
    row.hidden = Boolean(kind && row.dataset.kind !== kind) || !words.every(word => text.includes(word));
  });
  const found = visible();
  list.hidden = !found.length; none.hidden = Boolean(found.length);
  say(''); select(found[0]);
}
function copy() {
  if (selected) say(panel.dataset.copied.replace('%s', selected.querySelector('span').textContent));
}

input.addEventListener('input', filter);
input.addEventListener('keydown', event => {
  if (event.isComposing) return;
  const found = visible(), step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
  if (step && found.length) { say(''); select(found[Math.max(0, Math.min(found.length - 1, found.indexOf(selected) + step))]); }
  else if (event.key === 'Enter') copy();
  else if (event.key === 'Escape' && input.value) { input.value = ''; filter(); }
  else return;
  event.preventDefault();
});
kinds.forEach(button => button.addEventListener('click', () => {
  kind = button.dataset.kind;
  kinds.forEach(other => other.setAttribute('aria-pressed', String(other === button)));
  filter();
}));
rows.forEach(row => {
  row.addEventListener('click', () => { say(''); select(row); });
  row.addEventListener('dblclick', copy);
});
input.disabled = false;
filter();
