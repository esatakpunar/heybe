// A screenshot to take on the page: select an area, then use the card like in the app.
// Everything is drawn here; nothing leaves the page or touches the clipboard.
{
  const $ = selector => document.querySelector(selector);
  const words = JSON.parse($('#words').textContent).shot;
  const stage = $('.shot'), scene = $('.shot > canvas'), card = $('.card'), thumb = $('.card canvas'), status = $('.card p');
  const editor = $('.edit'), sheet = $('.edit canvas'), after = $('.after'), tools = [...document.querySelectorAll('[data-tool]')];
  const W = 1000, H = 540, scale = 2;
  const font = (size, weight = 600) => `${weight} ${size}px -apple-system, "Segoe UI", system-ui, sans-serif`;
  // Each text knows its place, which stands in for text recognition.
  const pass = words.pass, texts = [
    [pass.from, 118, 176, 40, 700], [pass.to, 420, 176, 40, 700],
    [pass.nameLabel, 118, 238, 17, 400], [pass.name, 118, 268, 27, 650],
    [pass.gateLabel, 118, 330, 17, 400], [pass.gate, 118, 374, 46, 750],
    [pass.seatLabel, 292, 330, 17, 400], [pass.seat, 292, 374, 46, 750],
    [pass.timeLabel, 452, 330, 17, 400], [pass.time, 452, 374, 46, 750],
    [pass.codeLabel, 700, 238, 17, 400], [pass.code, 700, 268, 27, 650]
  ];
  let base, marks = [], tool = 'blur', area = null, start = null, over = false;
  // The pass stands in for a window.
  const frame = { x: 74, y: 74, w: 852, h: 350 }, inside = at => at.x > frame.x && at.y > frame.y && at.x < frame.x + frame.w && at.y < frame.y + frame.h;

  function canvas(width, height) { return Object.assign(document.createElement('canvas'), { width, height }); }
  const picture = canvas(W * scale, H * scale);
  function boxes() { const c = picture.getContext('2d'); return texts.map(([text, x, y, size, weight]) => { c.font = font(size, weight); return { text, x, y: y - size * .8, w: c.measureText(text).width, h: size }; }); }
  function draw() {
    const c = picture.getContext('2d'); c.setTransform(scale, 0, 0, scale, 0, 0);
    // The same wallpaper as the desk above.
    const blend = (from, to) => { const g = c.createLinearGradient(0, 0, W * .5, H); g.addColorStop(0, from); g.addColorStop(1, to); return g; };
    const dark = matchMedia('(prefers-color-scheme: dark)').matches, tones = dark ? [['#27324c', '#1f2940'], ['#2b3a5e', '#253252'], ['#223052', '#1c2745']] : [['#dfe9f6', '#a9c2e6'], ['#9ab6e0', '#7f9fd6'], ['#7391cc', '#5a78ba']];
    c.fillStyle = blend(...tones[0]); c.fillRect(0, 0, W, H);
    [[350, 230, 330, 250], [470, 380, 480, 400]].forEach(([left, high, low, right], index) => { c.fillStyle = blend(...tones[index + 1]); c.beginPath(); c.moveTo(0, left); c.bezierCurveTo(W * .25, high, W * .65, low + 90, W, right); c.lineTo(W, H); c.lineTo(0, H); c.fill(); });
    c.fillStyle = '#fbfcfd'; c.beginPath(); c.roundRect(74, 74, 852, 350, 20); c.fill();
    c.fillStyle = '#a3283f'; c.beginPath(); c.roundRect(74, 74, 852, 48, [20, 20, 0, 0]); c.fill();
    c.fillStyle = '#fff'; c.font = font(20, 650); c.fillText(pass.title, 118, 105);
    c.strokeStyle = '#c6ced4'; c.lineWidth = 3; c.setLineDash([3, 9]); c.beginPath(); c.moveTo(655, 134); c.lineTo(655, 412); c.stroke(); c.setLineDash([]);
    c.strokeStyle = '#a3283f'; c.beginPath(); c.moveTo(340, 163); c.lineTo(396, 163); c.moveTo(384, 154); c.lineTo(396, 163); c.lineTo(384, 172); c.stroke();
    texts.forEach(([text, x, y, size, weight]) => { c.font = font(size, weight); c.fillStyle = weight === 400 ? '#525b66' : '#171a1f'; c.fillText(text, x, y); });
    c.fillStyle = '#171a1f'; for (let i = 0, x = 700; x < 884; i++) { const w = [3, 6, 2, 4, 8, 3][i * 7 % 6]; c.fillRect(x, 304, w, 76); x += w + [3, 5, 4][i % 3]; }
  }
  function paint() {
    const c = scene.getContext('2d'); c.drawImage(picture, 0, 0);
    if (!area && over) {
      c.beginPath(); c.roundRect(frame.x * scale, frame.y * scale, frame.w * scale, frame.h * scale, 20 * scale);
      c.fillStyle = 'rgb(10 122 255 / .12)'; c.fill(); c.strokeStyle = '#0a7aff'; c.lineWidth = 7; c.stroke();
    }
    if (!area) return;
    const [x, y, w, h] = [area.x, area.y, area.w, area.h].map(value => value * scale);
    c.fillStyle = 'rgb(0 0 0 / .45)'; c.fillRect(0, 0, W * scale, H * scale);
    if (w && h) c.drawImage(picture, x, y, w, h, x, y, w, h);
    c.strokeStyle = '#fff'; c.lineWidth = 2.5; c.strokeRect(x, y, w, h);
    c.font = font(26); c.fillStyle = '#fff'; c.fillText(`${Math.round(area.w)} × ${Math.round(area.h)}`, Math.min(x + w + 12, W * scale - 160), Math.min(y + h + 32, H * scale - 12));
  }
  function point(event, target, width, height) {
    const box = target.getBoundingClientRect(), clamp = (value, top) => Math.max(0, Math.min(top, value));
    return { x: clamp((event.clientX - box.left) / box.width * width, width), y: clamp((event.clientY - box.top) / box.height * height, height) };
  }
  const span = (a, b) => ({ x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), w: Math.abs(a.x - b.x), h: Math.abs(a.y - b.y) });

  // MARK: Taking it

  function take(rect) {
    area = rect; marks = [];
    base = canvas(Math.round(rect.w * scale), Math.round(rect.h * scale));
    base.getContext('2d').drawImage(picture, -rect.x * scale, -rect.y * scale);
    area = null; paint(); editor.hidden = true; card.hidden = true;
    requestAnimationFrame(() => { card.hidden = false; render(thumb); status.textContent = words.copied; after.textContent = words.taken; });
    card.dataset.x = rect.x; card.dataset.y = rect.y;
  }
  scene.addEventListener('pointerdown', event => { if (event.button) return; start = point(event, scene, W, H); over = false; scene.setPointerCapture(event.pointerId); card.hidden = true; paint(); });
  scene.addEventListener('pointermove', event => {
    const at = point(event, scene, W, H);
    if (start) { if (area || Math.hypot(at.x - start.x, at.y - start.y) > 6) { area = span(start, at); paint(); } }
    else if (over !== inside(at)) { over = !over; paint(); }
  });
  scene.addEventListener('pointerleave', () => { if (over) { over = false; paint(); } });
  function finish() {
    if (!start) return;
    const at = start, rect = area; start = null; area = null;
    if (!rect) { if (inside(at)) whole(); else { paint(); after.textContent = words.small; } return; }
    if (rect.w >= 40 && rect.h >= 30) take(rect); else { paint(); after.textContent = words.small; }
  }
  scene.addEventListener('pointerup', finish);
  scene.addEventListener('pointercancel', () => { start = null; area = null; paint(); });
  const whole = () => { take(frame); };
  scene.addEventListener('keydown', event => { if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); whole(); } });
  $('.whole').addEventListener('click', whole);

  // MARK: The card and the editor

  function render(target, extra) {
    target.width = base.width; target.height = base.height;
    const c = target.getContext('2d'); c.drawImage(base, 0, 0);
    [...marks, ...(extra ? [extra] : [])].forEach(mark => {
      if (mark.tool === 'blur') {
        const x = Math.round(mark.x), y = Math.round(mark.y), w = Math.round(mark.w), h = Math.round(mark.h), size = 22;
        if (w < 2 || h < 2) return;
        const small = canvas(Math.max(1, Math.round(w / size)), Math.max(1, Math.round(h / size))), s = small.getContext('2d');
        s.drawImage(target, x, y, w, h, 0, 0, small.width, small.height);
        c.imageSmoothingEnabled = false; c.drawImage(small, x, y, w, h); c.imageSmoothingEnabled = true;
      } else {
        const angle = Math.atan2(mark.to.y - mark.from.y, mark.to.x - mark.from.x), tipAt = offset => [mark.to.x - 38 * Math.cos(angle + offset), mark.to.y - 38 * Math.sin(angle + offset)];
        c.strokeStyle = '#e0334f'; c.lineWidth = 11; c.lineCap = c.lineJoin = 'round';
        c.beginPath(); c.moveTo(mark.from.x, mark.from.y); c.lineTo(mark.to.x, mark.to.y); c.moveTo(...tipAt(.5)); c.lineTo(mark.to.x, mark.to.y); c.lineTo(...tipAt(-.5)); c.stroke();
      }
    });
  }
  // What a reader could still make out: inside the picture and not pixelated.
  function readable() {
    const left = Number(card.dataset.x), top = Number(card.dataset.y);
    return boxes().filter(box => {
      const x = (box.x + box.w / 2 - left) * scale, y = (box.y + box.h / 2 - top) * scale;
      return x > 0 && y > 0 && x < base.width && y < base.height && !marks.some(mark => mark.tool === 'blur' && x > mark.x && x < mark.x + mark.w && y > mark.y && y < mark.y + mark.h);
    }).map(box => box.text).join(' ');
  }
  function pick(name) { tool = name; tools.forEach(button => button.setAttribute('aria-pressed', String(button.dataset.tool === name))); }
  tools.forEach(button => button.addEventListener('click', () => pick(button.dataset.tool)));
  $('[data-do=copy]').addEventListener('click', () => { status.textContent = words.copied; after.textContent = words.copiedImage; });
  $('[data-do=text]').addEventListener('click', () => { const text = readable(); status.textContent = text ? words.copiedText : words.noText; after.textContent = text ? words.text.replace('%s', text) : words.noText; });
  $('[data-do=close]').addEventListener('click', () => { card.hidden = true; after.textContent = words.kept; scene.focus({ preventScroll: true }); });
  $('[data-do=edit]').addEventListener('click', () => { card.hidden = true; editor.hidden = false; pick('blur'); render(sheet); after.textContent = words.editing; sheet.focus({ preventScroll: true }); });
  $('[data-do=undo]').addEventListener('click', () => { marks.pop(); render(sheet); });
  $('[data-do=done]').addEventListener('click', () => { editor.hidden = true; card.hidden = false; render(thumb); status.textContent = words.copiedEdit; after.textContent = words.saved; $('[data-do=text]').focus({ preventScroll: true }); });
  let from = null;
  const mark = to => tool === 'blur' ? { tool, ...span(from, to) } : { tool, from, to };
  sheet.addEventListener('pointerdown', event => { if (event.button) return; from = point(event, sheet, base.width, base.height); sheet.setPointerCapture(event.pointerId); });
  sheet.addEventListener('pointermove', event => { if (from) render(sheet, mark(point(event, sheet, base.width, base.height))); });
  sheet.addEventListener('pointerup', event => {
    if (!from) return;
    const to = point(event, sheet, base.width, base.height);
    if (Math.hypot(to.x - from.x, to.y - from.y) > 16) marks.push(mark(to)); else touch(to);
    from = null; render(sheet);
  });
  sheet.addEventListener('pointercancel', () => { from = null; render(sheet); });
  // Nobody has to drag: a click hides the text under it, or lets an arrow point there.
  const placed = () => boxes().map(box => ({ x: (box.x - card.dataset.x - 6) * scale, y: (box.y - card.dataset.y - 6) * scale, w: (box.w + 12) * scale, h: (box.h + 12) * scale }))
    .filter(box => box.x + box.w > 0 && box.y + box.h > 0 && box.x < base.width && box.y < base.height);
  function touch(at) {
    if (tool === 'arrow') return marks.push({ tool, from: { x: at.x + (at.x > base.width / 2 ? -150 : 150), y: at.y + (at.y > base.height / 2 ? -100 : 100) }, to: at });
    const box = placed().find(box => at.x >= box.x && at.x <= box.x + box.w && at.y >= box.y && at.y <= box.y + box.h);
    marks.push({ tool, ...(box ?? { x: at.x - 60, y: at.y - 35, w: 120, h: 70 }) });
  }
  // Return works on the last text in the picture, which is the booking code when it is there.
  sheet.addEventListener('keydown', event => {
    if (event.key !== 'Enter' && event.key !== ' ') return;
    event.preventDefault();
    const box = placed().at(-1) ?? { x: base.width / 2, y: base.height / 2, w: 0, h: 0 };
    touch({ x: box.x + box.w / 2, y: box.y + box.h / 2 }); render(sheet);
  });

  scene.width = W * scale; scene.height = H * scale;
  matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => { draw(); paint(); });
  draw(); paint(); stage.hidden = false; $('.whole').hidden = false;
}
