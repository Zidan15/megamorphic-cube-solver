// Makes the guide move: the puzzle next to the text shows what you are reading about.
// Without this script, or without 3D, the page still works: a picture and all the words.
import { Picture, parse, run, solved, turned, wrong, kind, place, words, view, spin, after, blend } from './puzzle.js';

const page = document.documentElement, stage = document.querySelector('.stage');
const calm = matchMedia('(prefers-reduced-motion: reduce)');
const all = value => Array(26).fill(value);
const none = () => all(0);

// ---- The parts of the stage ---------------------------------------------------------------

const DRAWINGS = {
  play: '<path d="M7.5 4.6v14.8L19.4 12z"/>', pause: '<path d="M6.8 5h3.7v14H6.8zM13.5 5h3.7v14h-3.7z"/>',
  next: '<path d="M5.5 5v14l9.6-7zM16 5h2.6v14H16z"/>', back: '<path d="M18.5 5v14l-9.6-7zM5.4 5H8v14H5.4z"/>',
  cube: '<path fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round" d="M12 3l7.8 4.5v9L12 21l-7.8-4.5v-9zM12 12l7.8-4.5M12 12v9M12 12L4.2 7.5"/>',
  reset: '<path fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" d="M5 12.6a7 7 0 1 0 2.3-5.7M7 3.4v3.9h3.9"/>',
};
const drawing = name => `<svg viewBox="0 0 24 24" aria-hidden="true">${DRAWINGS[name]}</svg>`;
const button = (name, label, does, inside = drawing(name)) => {
  const b = document.createElement('button'); b.type = 'button'; b.className = 'round ' + name; b.innerHTML = inside;
  b.setAttribute('aria-label', label); b.title = label; b.addEventListener('click', does); return b;
};

const box = document.createElement('div'); box.className = 'view';
const canvas = document.createElement('canvas'); canvas.tabIndex = 0; canvas.setAttribute('role', 'img');
canvas.setAttribute('aria-label', 'The puzzle in 3D. Drag it or use the arrow keys to look around.');
box.innerHTML = '<svg aria-hidden="true"><g><path class="way" stroke="#0D1018" stroke-opacity=".8" stroke-width="13"/><path class="way" stroke="#fff" stroke-width="7"/><path class="tip" fill="#fff" stroke="#0D1018" stroke-opacity=".8" stroke-width="2.5" stroke-linejoin="round"/><circle r="17" fill="#fff" stroke="#0D1018" stroke-width="2.5"/><text></text></g></svg>';
box.prepend(canvas);
const arrow = box.querySelector('g'), [under, line, tip] = arrow.querySelectorAll('path'), badge = arrow.querySelector('circle'), letter = arrow.querySelector('text');
const note = document.createElement('p'); note.className = 'note';
const tools = document.createElement('div'); tools.className = 'tools'; tools.setAttribute('role', 'group'); tools.setAttribute('aria-label', 'Puzzle controls');

// ---- What you see right now, and what it is on its way to -----------------------------------

let pic, position = solved(), look = view(-.7, .55), cube = 0, dim = none(), glow = none(), lift = none();
const goal = { look, cube: 0, dim: none(), glow: none(), lift: none(), glide: 150 };
let scene = null, list = [], at = 0, job = null, playing = false, eager = false, quiet = false, slow = false, asCube = false, timer = 0, awake = false, last = 0, drag = null, drift = [0, 0], lost = false;

const ease = t => t < .5 ? 4 * t * t * t : 1 - (2 - 2 * t) ** 3 / 2;
const wake = () => { if (!awake && !lost) { awake = true; last = 0; requestAnimationFrame(frame); } };

function frame(time) {
  const passed = last ? Math.min(50, time - last) : 16, still = calm.matches; last = time; let busy = false;
  const step = still ? 1 : 1 - Math.exp(-passed / goal.glide), quick = still ? 1 : 1 - Math.exp(-passed / 90);
  // the way you look at it
  if (goal.look) {
    const near = Math.abs(look.reduce((s, x, i) => s + x * goal.look[i], 0));
    if (near < .999999) { look = blend(look, goal.look, step); busy = true; } else look = goal.look;
  } else if (!drag && Math.hypot(...drift) > .0004) {
    turnView(drift[0] * passed / 16, drift[1] * passed / 16); drift = drift.map(x => x * Math.exp(-passed / 240)); busy = true;
  }
  // between Mastermorphix and cube
  const rest = goal.cube - cube; if (Math.abs(rest) > .0005) { cube = still ? goal.cube : cube + Math.sign(rest) * Math.min(Math.abs(rest), passed / 750); busy = true; } else cube = goal.cube;
  // the layer that turns
  const turn = job?.turn; let angle = 0, shown = 0;
  if (job) {
    busy = true; job.time += passed / (slow ? 2.2 : 1); const t = job.time - job.aim;
    if (turn) { angle = turn.angle * ease(Math.min(1, Math.max(0, t / job.go))); shown = job.aim ? Math.min(1, job.time / (job.aim * .4)) * (1 - Math.max(0, Math.min(1, (t / job.go - .55) / .45))) : 0; }
    if (t >= job.go + job.rest) { const done = job; job = null; if (done.turn) position = turned(position, done.turn); angle = 0; shown = 0; done.then(); }
  }
  // which pieces stand out
  const layer = job?.turn && shown > 0 && job.turn, beside = layer ? position.map(p => layer.layers.includes(place(p).reduce((s, x, i) => s + x * layer.axis[i], 0)) ? 0 : .42) : null;
  for (const [now, to] of [[dim, beside ? goal.dim.map((x, i) => Math.max(x, beside[i])) : goal.dim], [glow, goal.glow], [lift, goal.lift]]) for (let i = 0; i < 26; i++) {
    const d = to[i] - now[i]; if (Math.abs(d) > .004) { now[i] += d * quick; busy = true; } else now[i] = to[i];
  }
  draw(job && turn, angle); point(job && turn, shown);
  if (busy || job) requestAnimationFrame(frame); else awake = false;
}

const draw = (turn, angle) => pic.draw({ state: position, look, turn, angle, cube: ease(cube), dim, glow, lift });

/** The arrow of a turn, with its letter at the start. */
function point(turn, shown) {
  arrow.style.opacity = turn ? shown : 0; if (!turn || !shown) return;
  const a = pic.arrow(turn, look), end = a.line.slice(0, 30), [x, y] = a.to, dx = x - a.before[0], dy = y - a.before[1], l = Math.hypot(dx, dy) || 1, u = dx / l, v = dy / l;
  const d = 'M' + end.map(p => p.map(n => n.toFixed(1)).join()).join('L'); under.setAttribute('d', d); line.setAttribute('d', d);
  const [bx, by] = a.before; tip.setAttribute('d', `M${bx + u * 24} ${by + v * 24}L${bx - v * 13} ${by + u * 13}L${bx + v * 13} ${by - u * 13}Z`);
  badge.setAttribute('cx', a.from[0]); badge.setAttribute('cy', a.from[1]); letter.setAttribute('x', a.from[0]); letter.setAttribute('y', a.from[1]); letter.textContent = turn.name;
}

// ---- Playing turns ------------------------------------------------------------------------

const say = (big, small = '') => { note.innerHTML = ''; if (big) note.append(Object.assign(document.createElement('b'), { textContent: big })); note.append(small); };

/** Plays the entry the list is at. back: undo the one before it. */
function one(back = false) {
  const e = list[back ? at - 1 : at], half = e.turn && Math.abs(e.turn.quarters) === 2, pace = e.pace || 1;
  if (back) { at--; const t = { ...e.turn, angle: -e.turn.angle }; job = { turn: t, time: 0, aim: 0, go: 260, rest: 0, then: paint }; paint(); return wake(); }
  job = { turn: e.turn, time: 0, aim: e.aim ?? 430 * pace, go: (e.go ?? (half ? 900 : 620)) * pace, rest: e.rest ?? 120 * pace, then: finished };
  if (e.start) e.start(); tell(e); paint(); wake();
}
function tell(e) {
  if (e.say) return say(...e.say);
  const count = e.round ? `Round ${e.round[0]} of ${e.round[1]}` : list.length > 1 ? `Turn ${at + 1} of ${list.length}` : '';
  say(words(e.turn), [e.turn.name, count].filter(Boolean).join(', ').replace(/^(.+), (Round|Turn)/, (_, n, w) => `${n}, ${w.toLowerCase()}`));
}
function finished() {
  at++;
  if (at < list.length) { if (playing) one(); else paint(); return; }
  if (scene.again && playing) { list = scene.again(); at = 0; return one(); }
  playing = false; paint(); if (!scene.keep) say('Done', 'Press play to see it again.');
}
function play() {
  clearTimeout(timer); if (!list.length) return; quiet = false; playing = true;
  if (at >= list.length) return start(() => one(), true);
  if (!job) one(); else paint();
}
/** After this nothing starts by itself any more. */
function pause() { clearTimeout(timer); quiet = true; playing = false; paint(); }
const toggle = () => playing ? pause() : play();
/** One step by hand. A turn that is on its way jumps to its end first. */
function step(back) {
  pause(); if (job) { const done = job; job = null; if (done.turn) position = turned(position, done.turn); done.then(); }
  if (!back) { if (at < list.length) one(); }
  else if (at > 0) { if (list[at - 1].turn) one(true); else { at = Math.max(0, at - 2); one(); } }
}

/** Puts the puzzle into the scene's first position. With a short fade if it has to jump. again: you keep your own view. */
function start(then, again = false) {
  const first = scene.first, here = scene, same = !job && position.every((p, i) => String(p.m) === String(first[i].m));
  const put = () => {
    if (scene !== here) return; const mine = goal.look; job = null; position = first; at = 0; list = scene.list; Object.assign(goal, scene.goal()); if (again) goal.look = mine; box.classList.remove('away');
    if (!same) { dim = [...goal.dim]; glow = [...goal.glow]; lift = [...goal.lift]; if (goal.look && !drag) look = goal.look; }
    paint(); wake(); then?.();
  };
  if (same) return put();
  box.classList.add('away'); clearTimeout(timer); timer = setTimeout(put, calm.matches ? 0 : 170);
}

/** Shows a scene. now: somebody pressed its button. early: you are still reading what the turns are for, so they wait. */
function show(next, now = false, early = false) {
  eager = !early; if (now) { busyUntil = performance.now() + 1000; clearTimeout(waiting); }
  if (scene === next) { if (now) toggle(); else if (!box.classList.contains('away')) soon(); return; }
  clearTimeout(timer); scene?.at?.classList.remove('on'); scene = next; scene.at?.classList.add('on'); playing = false; goal.glide = scene.glide || 150;
  say(...(scene.say || [])); start(() => now ? play() : soon());
}
/** Starts by itself in a moment, unless somebody paused or wants less motion. */
function soon() {
  if (!eager || !list.length || at || playing || job || quiet || calm.matches) return;
  clearTimeout(timer); timer = setTimeout(play, scene.soon ?? 800);
}

/** Buttons and words follow the player. */
function paint() {
  const has = list.length > 0; note.setAttribute('aria-live', playing ? 'off' : 'polite'); // read aloud when you go step by step
  for (const b of [tools.querySelector('.play'), scene?.button]) if (b) {
    const icon = playing ? 'pause' : 'play'; if (b.dataset.icon !== icon) { b.dataset.icon = icon; if (!b.closest('.keys')) b.innerHTML = drawing(icon); }
    b.classList.toggle('busy', playing); if (!b.closest('.keys')) { const label = playing ? 'Pause' : b === scene.button ? 'Show these turns' : 'Play'; b.setAttribute('aria-label', label); b.title = label; }
  }
  if (shown !== scene?.button && shown) { shown.classList.remove('busy'); if (!shown.closest('.keys')) { shown.innerHTML = drawing('play'); shown.dataset.icon = 'play'; shown.setAttribute('aria-label', 'Show these turns'); } }
  shown = scene?.button;
  tools.querySelector('.play').disabled = !has; tools.querySelector('.back').disabled = !has || at === 0 || !!scene.again; tools.querySelector('.next').disabled = !has || at >= list.length;
  tools.querySelector('.cube').setAttribute('aria-pressed', goal.cube === 1);
  const mark = job && list[at]?.word; if (mark !== marked) { marked?.classList.remove('now'); mark?.classList.add('now'); marked = mark; }
  scene?.at?.classList.toggle('busy', !!mark);
}
let shown = null, marked = null;

// ---- Scenes: what belongs to which part of the text ---------------------------------------

const STEP = { U: [0, 1, 0], D: [0, -1, 0], R: [1, 0, 0], L: [-1, 0, 0], F: [0, 0, 1], B: [0, 0, -1] };
const spots = text => text.split(/\s+/).filter(Boolean).map(name => String([...name].reduce((p, l) => p.map((x, i) => x + STEP[l][i]), [0, 0, 0])));
const pieces = (state, text) => { const s = spots(text); return state.map(p => +s.includes(String(place(p)))); };
const FAINT = .87; // pieces that are not finished yet
const lookAt = text => view(...text.split(' ').map(Number));

/** A still picture: the pieces at these places stand out, or all pieces of a kind. */
function still({ from = '', mark = '', of, look: way = '-.7 .55', say, cube, ...more }) {
  const first = run(solved(), from), stands = of ? first.map(p => +(kind(p) === of)) : pieces(first, mark), any = stands.includes(1);
  return { first, list: [], say, keep: true, goal: () => ({ look: lookAt(way), cube: +(asCube || !!cube), glow: stands, dim: any ? stands.map(x => (1 - x) * .8) : none(), lift: of ? stands.map(x => x * .42) : none() }), ...more };
}

/** A row of turns, read from the words in the page: "(R' D' R D) ×2 U". */
function row(p) {
  const turns = [], text = document.createElement('span'); // the turns in the order they are done; in the text each one stands once
  const nodes = p.textContent.trim().split(/\s+/); p.textContent = ''; p.append(text);
  let group = null;
  nodes.forEach((word, i) => {
    if (i) text.append(' ');
    if (word[0] === '×') { text.append(word); const times = +word.slice(1); for (let r = 1; r <= times; r++) turns.push(...group.map(e => ({ ...e, round: [r, times] }))); group = null; return; }
    if (word[0] === '(') { group = []; text.append('('); word = word.slice(1); }
    const close = word.endsWith(')'); if (close) word = word.slice(0, -1);
    const span = Object.assign(document.createElement('span'), { className: 't', textContent: word }); text.append(span); if (close) text.append(')');
    const e = { turn: parse(word)[0], word: span }; (group || turns).push(e);
  });
  const rounds = +p.dataset.rounds || 1, list = rounds === 1 ? turns : Array.from({ length: rounds }, (_, r) => turns.map(e => ({ ...e, round: [r + 1, rounds] }))).flat();
  for (const e of list) if (e.round?.[0] > 1) e.pace = .62; // seen it once: faster
  // What the turns are about: pieces that are wrong before and right afterwards. Pieces that are wrong in both are not finished yet.
  const from = p.dataset.from, first = run(solved(), from), turnedBy = parse(from).filter(t => t.name === 'y').length % 4, back = turnedBy ? Array(4 - turnedBy).fill('y').join(' ') : '';
  const before = wrong(run(first, back)), end = wrong(run(list.reduce((s, e) => turned(s, e.turn), first), back)), fixed = before.filter(i => !end.includes(i)), some = fixed.some(i => kind(first[i]) !== 'diamond');
  const glows = p.dataset.mark ? pieces(first, p.dataset.mark) : first.map((q, i) => +(fixed.includes(i) && (!some || kind(q) !== 'diamond')));
  const dims = p.dataset.dim !== undefined ? pieces(first, p.dataset.dim).map(x => x * FAINT) : first.map((q, i) => before.includes(i) && end.includes(i) && kind(q) !== 'diamond' ? FAINT : 0);
  const made = { at: p, first, list, say: [list.length === 1 ? '1 turn' : `${list.length} turns`, ''], goal: () => ({ look: lookAt(p.dataset.look), cube: +asCube, glow: glows, dim: dims, lift: none() }) };
  made.button = button('play', 'Show these turns', () => show(made, true)); p.prepend(made.button);
  return made;
}

/** One letter to try. */
function key(li) {
  const name = li.querySelector('b').textContent, b = document.createElement('button'); b.type = 'button'; b.append(...li.childNodes); li.append(b);
  const list = [{ turn: parse(name)[0], aim: 520, go: 850, rest: 700 }];
  const made = { button: b, first: solved(), list, keep: true, goal: () => ({ look: lookAt('LDB'.includes(name[0]) ? { L: '.6 .4', D: '-.6 -.35', B: '-2.4 .5' }[name[0]] : '-.6 .45'), cube: +asCube, glow: none(), dim: none(), lift: none() }) };
  b.addEventListener('click', () => { if (scene === made) { at = list.length; play(); } else show(made, true); });
}

// Two real solutions from the app: mixed with 25 turns, solved with 22.
const LOOP = [
  ["F D B' R F2 D F' R' F R' L R' D L' D' B2 D' F2 B2 F D2 L U2 D F2", "U' D2 F2 B' D B2 D L F2 U' R2 F2 R2 L2 U F2 U' B2 R2 D' B2 D"],
  ["D' F R U B' D2 F D2 U' L2 F' U' L' R' D L2 B' L F R' L2 D' F R' F", "R D F D R2 U F R' U L2 D' L2 U' B2 U F2 U' B2 U2 B2 L2 U2"],
];
let lap = 0;
function loop() {
  const [mix, solve] = LOOP[lap++ % LOOP.length], a = parse(mix), b = parse(solve);
  return [...a.map((turn, i) => ({ turn, aim: 0, go: 95, rest: i === a.length - 1 ? 900 : 0, say: ['Mixed with 25 turns'] })),
    ...b.map((turn, i) => ({ turn, aim: 190, go: Math.abs(turn.quarters) === 2 ? 420 : 320, rest: 40, say: [`Turn ${i + 1} of 22`] })), { aim: 0, go: 3200, rest: 0, say: ['Solved in 22 turns'] }];
}

/** A round trip along the six diamonds, like the six photos. */
function photos() {
  const stops = [['F', '.12 .12', 'Red and blue'], ['R', '-1.45 .12', 'Blue and green'], ['B', '-3 .12', 'Green and yellow'], ['L', '-4.58 .12', 'Yellow and red'], ['U', '-6.2 1.45', 'Red and green'], ['D', '-6.2 -1.45', 'Yellow and blue']];
  return stops.map(([side, way, name], i) => ({ aim: 0, go: 900, rest: 900, say: [name, `Photo ${i + 1} of 6`], start: () => { const g = pieces(position, side); goal.look = lookAt(way); goal.glow = g; goal.dim = g.map(x => (1 - x) * .55); } }));
}

const SCENES = {
  loop: () => ({ first: solved(), list: loop(), again: loop, keep: true, soon: 1200, say: ['This is the finished puzzle'], goal: () => ({ look: view(-.7, .5), cube: +asCube, glow: none(), dim: none(), lift: none() }) }),
  solved: () => still({ mark: 'U F', look: '-.4 .45', say: ['One diamond on top, one facing you'] }),
  cube: () => still({ cube: true, say: ['The same puzzle as a 3x3 cube'] }),
  diamond: () => still({ of: 'diamond', say: ['The 6 diamonds'] }),
  wedge: () => still({ of: 'wedge', say: ['The 12 wedges'] }),
  tip: () => still({ of: 'tip', say: ['The 4 tips'] }),
  centre: () => still({ of: 'centre', look: '.55 .62', say: ['The 4 face centres'] }),
  'belongs-centre': () => still({ mark: 'U F L UFL', look: '.62 .52', say: ['Red on three diamonds,', 'and the red face centre between them'] }),
  'belongs-wedge': () => still({ mark: 'U F UF', look: '-.1 .6', say: ['Red on both diamonds,', 'and the red wedge between them'] }),
  'belongs-tip': () => still({ mark: 'U F R UFR', look: '-.785 .6', say: ['Red, green and blue, each on two diamonds,', 'and the tip between them'] }),
  'turned-diamond': () => still({ from: "U R L U2 R' L' U R L U2 R' L'", mark: 'U', look: '-.5 .85', say: ['This one is half a turn off'] }),
  bottom: () => still({ mark: 'D', look: '-.6 -.5', say: ['Yellow and blue at the bottom'] }),
  same: () => still({ mark: 'UF UL FL', look: '.62 .52', say: ['The three red wedges look the same'] }),
  scan: () => ({ first: solved(), list: photos(), keep: true, glide: 260, say: ['Six diamonds, six photos'], goal: () => ({ look: view(-.3, .3), cube: 0, glow: none(), dim: none(), lift: none() }) }),
};

/** The last scene above the line you are reading at. */
let marks = [], picked = null, waiting = 0, busyUntil = 0; // a pressed button counts for more than a page that is still scrolling
function pick() {
  const wide = getComputedStyle(stage).gridColumnStart === '2', y = innerHeight * (wide ? .45 : .66); let best = marks[0];
  for (const m of marks) { if (m.element.getBoundingClientRect().top <= y) best = m; }
  if (best === picked) return; picked = best; clearTimeout(waiting); if (performance.now() > busyUntil) waiting = setTimeout(() => show(best.scene ??= best.make(), false, best.early), 140);
}
/** Where a scene begins. A row of turns shows its first position from its heading on, and plays when you get to the row. */
function mark(element) {
  const own = { element, scene: element.made, make: SCENES[element.dataset.scene] }; if (!element.made) return [own];
  let top = element; while (!/^H[23]$/.test(top.tagName) && top.previousElementSibling && !top.previousElementSibling.matches('.turns, [data-scene]')) top = top.previousElementSibling;
  return top === element ? [own] : [{ element: top, scene: element.made, early: true }, own];
}

// ---- Looking around -----------------------------------------------------------------------

function turnView(x, y) { look = after(after(spin(0, 1, 0, x), spin(1, 0, 0, y)), look); }
box.addEventListener('pointerdown', e => { if (e.button) return; drag = { id: e.pointerId, x: e.clientX, y: e.clientY, time: e.timeStamp }; drift = [0, 0]; box.setPointerCapture(e.pointerId); });
box.addEventListener('pointermove', e => {
  if (drag?.id !== e.pointerId) return; const x = (e.clientX - drag.x) * .0095, y = (e.clientY - drag.y) * .0095, passed = Math.max(4, e.timeStamp - drag.time);
  goal.look = null; turnView(x, y); drift = [x, y].map((v, i) => .5 * drift[i] + .5 * v * 16 / passed); drag = { id: e.pointerId, x: e.clientX, y: e.clientY, time: e.timeStamp }; wake();
});
for (const end of ['pointerup', 'pointercancel']) box.addEventListener(end, e => { if (drag?.id !== e.pointerId) return; if (calm.matches || e.timeStamp - drag.time > 90) drift = [0, 0]; drag = null; wake(); });
canvas.addEventListener('keydown', e => {
  const way = { ArrowLeft: [-.25, 0], ArrowRight: [.25, 0], ArrowUp: [0, -.25], ArrowDown: [0, .25] }[e.key]; if (!way) return; e.preventDefault();
  const from = goal.look || look; goal.look = after(after(spin(0, 1, 0, way[0]), spin(1, 0, 0, way[1])), from); drift = [0, 0]; wake();
});

// ---- Start --------------------------------------------------------------------------------

function begin() {
  pic = new Picture(canvas);
  const speed = button('speed', 'Slow motion', () => { slow = !slow; speed.setAttribute('aria-pressed', slow); }, '0.5×'), shape = button('cube', 'Show it as a cube', () => { asCube = goal.cube !== 1; goal.cube = +asCube; paint(); wake(); });
  speed.setAttribute('aria-pressed', false); const gap = Object.assign(document.createElement('span'), { className: 'gap' });
  tools.append(button('back', 'One turn back', () => step(true)), button('play', 'Play', toggle), button('next', 'One turn further', () => step(false)),
    gap, speed, shape, button('reset', 'Look at it from the start again', () => { drift = [0, 0]; goal.look = scene.goal().look; wake(); }));
  stage.append(box, note, tools);
  const fit = () => { if (!box.clientWidth || !box.clientHeight || lost) return; pic.size(canvas.clientWidth, canvas.clientHeight, Math.min(2, devicePixelRatio || 1), box.clientHeight); draw(); wake(); }; // at once: a new size empties the canvas
  new ResizeObserver(fit).observe(box); fit();
  canvas.addEventListener('webglcontextlost', e => { e.preventDefault(); lost = true; awake = false; stage.classList.remove('live'); });
  canvas.addEventListener('webglcontextrestored', () => { pic.setUp(); lost = false; stage.classList.add('live'); fit(); wake(); });

  for (const p of document.querySelectorAll('.turns')) p.made = row(p);
  for (const li of document.querySelectorAll('.keys li')) key(li);
  marks = [...document.querySelectorAll('[data-scene], .turns')].flatMap(mark);
  for (const m of marks) if (m.element.matches('tr')) {
    const img = m.element.querySelector('img'), b = document.createElement('button'), name = m.element.dataset.scene === 'centre' ? 'face centres' : m.element.dataset.scene + 's';
    b.type = 'button'; b.className = 'see'; b.setAttribute('aria-label', `Show the ${name} on the puzzle`); b.title = 'Show them'; img.replaceWith(b); b.append(img); b.addEventListener('click', () => show(m.scene ??= m.make()));
  }
  scene = marks[0].scene = marks[0].make(); Object.assign(goal, scene.goal()); list = scene.list; paint();
  page.classList.add('ready'); stage.classList.add('live');
  let ticking = false; const moved = () => { if (!ticking) { ticking = true; requestAnimationFrame(() => { ticking = false; pick(); }); } };
  addEventListener('scroll', moved, { passive: true }); addEventListener('resize', moved);
  document.addEventListener('visibilitychange', () => { last = 0; });
  scene = null; pick(); (window.requestIdleCallback || setTimeout)(() => pic.prepare());
}

try { begin(); } catch (e) { box.remove(); note.remove(); tools.remove(); page.classList.remove('ready'); stage.classList.remove('live'); console.info('The puzzle stays a picture here:', e.message); }
