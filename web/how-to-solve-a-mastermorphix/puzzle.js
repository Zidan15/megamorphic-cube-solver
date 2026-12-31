// The puzzle of the guide: how its 26 pieces turn, and how they are drawn (WebGL, no library).
import shapes from './shapes.js';

// ---- How it turns -------------------------------------------------------------------------
// x points right, y up and z at you. A piece knows its home (its place when solved) and the turn
// it has made since then: a 3x3 matrix, row by row.

const NONE = [1, 0, 0, 0, 1, 0, 0, 0, 1];
export const times = (a, b) => [0, 1, 2].flatMap(r => [0, 1, 2].map(c => a[r * 3] * b[c] + a[r * 3 + 1] * b[c + 3] + a[r * 3 + 2] * b[c + 6]));
export const applied = (m, v) => [0, 1, 2].map(r => m[r * 3] * v[0] + m[r * 3 + 1] * v[1] + m[r * 3 + 2] * v[2]);
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

/** The turn by an angle about an axis, counter-clockwise when the axis points at you. */
export function about([x, y, z], angle) {
  const s = Math.sin(angle), c = Math.cos(angle), t = 1 - c;
  return [c + x * x * t, x * y * t - z * s, x * z * t + y * s, y * x * t + z * s, c + y * y * t, y * z * t - x * s, z * x * t - y * s, z * y * t + x * s, c + z * z * t];
}
const whole = m => m.map(Math.round);

// The four coloured sides: yellow, red, blue, green, and the way each one faces.
export const SIDES = [[-1, -1, -1], [-1, 1, 1], [1, -1, 1], [1, 1, -1]];
const COLOURS = [[1, .886, .122], [1, .31, .431], [.173, .776, .949], [.373, .89, .353]];

// Letter: the axis it turns about (clockwise when that end points at you) and which layers go along.
const LETTERS = {
  U: [[0, 1, 0], [1]], D: [[0, -1, 0], [1]], R: [[1, 0, 0], [1]], L: [[-1, 0, 0], [1]], F: [[0, 0, 1], [1]], B: [[0, 0, -1], [1]],
  M: [[-1, 0, 0], [0]], E: [[0, -1, 0], [0]], S: [[0, 0, 1], [0]],
  y: [[0, 1, 0], [-1, 0, 1]], // the whole puzzle, seen from above
};

/** "R U2 F'" as a list of turns. */
export const parse = text => text.trim().split(/\s+/).filter(Boolean).map(name => {
  const [axis, layers] = LETTERS[name[0]], quarters = name[1] === '2' ? 2 : name[1] === "'" ? -1 : 1;
  return { name, axis, layers, quarters, angle: -quarters * Math.PI / 2 };
});

/** The solved puzzle. */
export function solved() {
  const all = [];
  for (const x of [-1, 0, 1]) for (const y of [-1, 0, 1]) for (const z of [-1, 0, 1]) if (x || y || z) all.push({ home: [x, y, z], m: NONE });
  return all;
}
export const place = piece => whole(applied(piece.m, piece.home));
export const moves = (piece, turn) => turn.layers.includes(dot(place(piece), turn.axis));
export const turned = (state, turn) => {
  const r = whole(about(turn.axis, turn.angle));
  return state.map(p => moves(p, turn) ? { home: p.home, m: times(r, p.m) } : p);
};
export const run = (state, text) => parse(text).reduce(turned, state);

/** diamond, wedge, tip or centre (a face centre): decided by where the piece belongs. */
export const kind = ({ home: [x, y, z] }) => ['', 'diamond', 'wedge', x * y * z > 0 ? 'tip' : 'centre'][Math.abs(x) + Math.abs(y) + Math.abs(z)];
/** The colours you see on a piece. */
export const colours = piece => {
  const least = { diamond: 1, wedge: 2, tip: 1, centre: 3 }[kind(piece)];
  return [0, 1, 2, 3].filter(c => dot(SIDES[c], piece.home) >= least);
};
const look = piece => colours(piece).map(c => c + ' ' + whole(applied(piece.m, SIDES[c]))).join();
/** Which pieces do not look like the solved puzzle, by their number in the list. */
export function wrong(state) {
  const want = new Map(solved().map(p => [String(place(p)), look(p)]));
  return state.flatMap((p, i) => want.get(String(place(p))) === look(p) ? [] : [i]);
}

/** A turn in plain words, for someone who holds the puzzle like in the picture. */
export function words({ name, axis, angle }) {
  const part = { U: 'Top', D: 'Bottom', R: 'Right side', L: 'Left side', F: 'Front', B: 'Back', M: 'Slice in the middle, left to right', E: 'Layer in the middle', S: 'Slice in the middle, front to back', y: 'Whole puzzle' }[name[0]];
  if (name[1] === '2') return `${part}: half a turn`;
  const watch = axis[2] ? [0, 1, 0] : [0, 0, 1], to = whole(applied(about(axis, angle), watch)); // where its top, or its front, ends up
  const way = to[1] ? (to[1] > 0 ? 'up' : 'down') : to[0] > 0 ? 'right' : 'left';
  return `${part}: ${axis[2] ? 'top' : 'front'} goes ${way}`;
}

// ---- The way you look at it ---------------------------------------------------------------
// A turn of the view is a quaternion [w, x, y, z]: free in every direction, and easy to blend.

export const spin = (x, y, z, angle) => { const s = Math.sin(angle / 2); return [Math.cos(angle / 2), x * s, y * s, z * s]; };
export const after = ([a, b, c, d], [w, x, y, z]) => [a * w - b * x - c * y - d * z, a * x + b * w + c * z - d * y, a * y - b * z + c * w + d * x, a * z + b * y - c * x + d * w];
export const view = (yaw, pitch) => after(spin(1, 0, 0, pitch), spin(0, 1, 0, yaw));
export const matrix = ([w, x, y, z]) => [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y), 2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x), 2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)];
export function blend(a, b, t) {
  let d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3], s = 1; if (d < 0) { d = -d; s = -1; }
  const angle = Math.acos(Math.min(1, d)), k = Math.sin(angle);
  const p = k < .001 ? 1 - t : Math.sin((1 - t) * angle) / k, q = (k < .001 ? t : Math.sin(t * angle) / k) * s;
  const out = a.map((x, i) => x * p + b[i] * q), n = Math.hypot(...out);
  return out.map(x => x / n);
}

// ---- Drawing ------------------------------------------------------------------------------

const AWAY = 14; // how far the eye is from the middle of the puzzle

const VERTEX = `
attribute vec3 place, facing, cubePlace, cubeFacing; attribute vec2 tag;
uniform mat3 turn; uniform vec3 shift, colour[4]; uniform vec2 fit; uniform float cube;
varying vec3 normal, at, base; varying float seam, cut;
void main() {
  at = turn * mix(place, cubePlace, cube) + shift;
  normal = turn * mix(facing, cubeFacing, cube);
  cut = step(3.5, tag.x); base = colour[int(tag.x - cut * 4. + .5)] * (1. - .25 * cut); seam = tag.y;
  float far = ${AWAY}. - at.z;
  gl_Position = vec4(at.xy * fit, (far * 1.8 - 25.) / 14., far / ${AWAY}.);
}`;
const FRAGMENT = `
#extension GL_OES_standard_derivatives : enable
precision highp float;
uniform float dim, glow; varying vec3 normal, at, base; varying float seam, cut;
const vec3 LIGHT = vec3(-.369, .616, .696), FILL = vec3(.710, -.355, .608);
void main() {
  vec3 n = normalize(normal), h = normalize(LIGHT + normalize(vec3(0., 0., ${AWAY}.) - at));
  float shine = max(dot(n, h), 0.);
  vec3 c = base * (.52 + .55 * max(dot(n, LIGHT), 0.) + .2 * max(dot(n, FILL), 0.)) + (.2 * pow(shine, 42.) + .02 * pow(shine, 6.)) * (1. - .65 * cut);
  c = mix(c, vec3(.085, .10, .145) + c * .2, dim);
  float soft = fwidth(seam) * .75 + .0005;
  float ring = glow * (1. - cut);
  c = mix(c, vec3(.03), ring * (1. - smoothstep(.125 - soft, .125 + soft, seam)) * .85);
  c = mix(c, vec3(1., .70, 0.), ring * (1. - smoothstep(.095 - soft, .095 + soft, seam)));
  c = mix(c, vec3(.082, .086, .106), (1. - smoothstep(.013 - soft, .013 + soft, seam)) * .9);
  gl_FragColor = vec4(c, 1.);
}`;

/** How far a point of the flat, straight-sided puzzle moves out on the rounded one, and back again. */
const SIZE = 2.25, NEAR = SIZE / Math.sqrt(3); // the sides of the flat one: n . p = SIZE
const outward = r => { const t = Math.min(1, r / NEAR), ball = NEAR * 2.6; return r + .8 / (ball - NEAR) * (ball - r) * t * t * (3 - 2 * t); };
const flat = p => {
  const far = Math.hypot(...p); let low = 0, high = far;
  for (let i = 0; i < 18; i++) { const r = (low + high) / 2; if (outward(r) < far) low = r; else high = r; }
  return p.map(x => x * low / (far || 1));
};

/**
 * The four kinds as triangles. Every corner has two places: on the Mastermorphix, and where it would be on a plain cube.
 * times: how often every triangle is cut into four. Twice makes a clean cube, not at all is enough for the Mastermorphix.
 */
function corners(times) {
  const bytes = text => Uint8Array.from(atob(text), c => c.charCodeAt(0)).buffer;
  const raw = new DataView(bytes(shapes.corners)), index = new Uint16Array(bytes(shapes.triangles));
  const read = i => ({
    at: [0, 2, 4].map(k => raw.getInt16(i * 12 + k, true) * 2.8 / 32767), facing: [6, 7, 8].map(k => raw.getInt8(i * 12 + k) / 127),
    colour: raw.getUint8(i * 12 + 9), seam: raw.getUint8(i * 12 + 10) / 400,
  });
  const middle = (a, b) => a.map((x, i) => (x + b[i]) / 2);
  const between = (a, b) => ({ at: middle(a.at, b.at), facing: middle(a.facing, b.facing), colour: a.colour, seam: (a.seam + b.seam) / 2 });
  const cut = (list, left) => !left ? list : cut(list.flatMap(([a, b, c]) => { const p = between(a, b), q = between(b, c), r = between(c, a); return [[a, p, r], [p, b, q], [r, q, c], [p, q, r]]; }), left - 1);
  const round = v => Math.pow(v.reduce((s, x) => s + x ** 9, 0), 1 / 9) || 1; // 1 on a cube with slightly soft edges
  const out = [], kinds = [];
  for (const { home, first, count } of shapes.kinds) {
    const list = []; for (let i = first; i < first + count; i += 3) list.push([0, 1, 2].map(k => read(index[i + k])));
    const start = out.length / 14;
    for (const v of cut(list, times).flat()) {
      const inside = v.colour > 3, p = flat(v.at), core = p.map((x, k) => home[k] ? home[k] / 2 : x), u = p.map((x, k) => home[k] ? Math.max(0, x * home[k] - .5) : 0);
      // How much further the coloured skin is in this direction. 1 on the skin itself.
      const skin = inside ? Math.min(...SIDES.map(n => { const go = dot(n, u.map((x, k) => x * home[k])); return go > 1e-6 ? (SIZE - dot(n, core)) / go : 99; })) : 1;
      const size = Math.min(1, 1 / skin) / round(u), cube = core.map((x, k) => 1.25 * (x + u[k] * home[k] * size));
      const steep = u.map((x, k) => home[k] * (x / round(u)) ** 8), s = Math.hypot(...steep) || 1;
      out.push(...v.at, ...v.facing, ...cube, ...(inside ? v.facing : steep.map(x => x / s)), v.colour, v.seam);
    }
    kinds.push([start, out.length / 14 - start]);
  }
  return { corners: new Float32Array(out), kinds };
}

/** Which of the four shapes a piece is, how that shape is turned to get there, and its colours in the shape's own order. */
function parts() {
  const keep = []; // the 12 turns that put the four sides on each other
  for (const a of [0, 1, 2, 3]) for (const b of [0, 1, 2, 3]) for (const c of [0, 1, 2, 3]) {
    const m = whole(times(about([1, 0, 0], a * Math.PI / 2), times(about([0, 1, 0], b * Math.PI / 2), about([0, 0, 1], c * Math.PI / 2))));
    if (SIDES.every(s => SIDES.some(t => String(t) === String(whole(applied(m, s))))) && !keep.some(k => String(k) === String(m))) keep.push(m);
  }
  return solved().map(({ home }) => {
    for (const [kind, shape] of shapes.kinds.entries()) for (const m of keep) if (String(whole(applied(m, shape.home))) === String(home)) {
      return { kind, m, colour: new Float32Array(SIDES.flatMap(s => COLOURS[SIDES.findIndex(t => String(t) === String(whole(applied(m, s))))])) };
    }
  });
}

export class Picture {
  /** Throws when the browser can't draw in 3D. */
  constructor(canvas) {
    this.canvas = canvas; this.parts = parts(); this.shapes = [];
    const gl = this.gl = canvas.getContext('webgl', { antialias: true, alpha: true, powerPreference: 'low-power' });
    if (!gl || !gl.getExtension('OES_standard_derivatives')) throw new Error('no 3D here');
    this.setUp();
  }
  setUp() {
    const { gl } = this, program = this.program = gl.createProgram();
    for (const [type, source] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, FRAGMENT]]) {
      const shader = gl.createShader(type); gl.shaderSource(shader, source); gl.compileShader(shader); gl.attachShader(program, shader);
    }
    gl.linkProgram(program); if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error('the drawing program does not work here');
    gl.useProgram(program); this.at = Object.fromEntries(['turn', 'shift', 'colour', 'fit', 'cube', 'dim', 'glow'].map(n => [n, gl.getUniformLocation(program, n)]));
    this.buffers = []; this.used = null;
    gl.enable(gl.DEPTH_TEST); gl.enable(gl.CULL_FACE); gl.clearColor(0, 0, 0, 0);
  }
  /** Works out the finer shapes before somebody asks for the cube. */
  prepare() { this.shapes[1] ??= corners(2); }
  /** Takes the plain shapes (0) or the finer ones for the cube (1), and tells which corners belong to each kind. */
  use(which) {
    const { gl, program } = this, shape = this.shapes[which] ??= corners(which * 2); if (this.used === which) return shape.kinds;
    const made = this.buffers[which]; gl.bindBuffer(gl.ARRAY_BUFFER, this.buffers[which] ??= gl.createBuffer()); if (!made) gl.bufferData(gl.ARRAY_BUFFER, shape.corners, gl.STATIC_DRAW);
    [['place', 3, 0], ['facing', 3, 3], ['cubePlace', 3, 6], ['cubeFacing', 3, 9], ['tag', 2, 12]].forEach(([name, size, from]) => {
      const a = gl.getAttribLocation(program, name); gl.enableVertexAttribArray(a); gl.vertexAttribPointer(a, size, gl.FLOAT, false, 56, from * 4);
    });
    this.used = which; return shape.kinds;
  }
  /** Fits the canvas to its box. room: the height the puzzle should fill, around the middle. */
  size(width, height, ratio, room = height) {
    this.width = width; this.height = height; this.room = room;
    const w = Math.round(width * ratio), h = Math.round(height * ratio);
    if (this.canvas.width !== w || this.canvas.height !== h) { this.canvas.width = w; this.canvas.height = h; }
    this.gl.viewport(0, 0, w, h);
  }
  get unit() { return Math.min(this.width / 8.2, this.room / 7.4); } // pixels for one piece width
  /**
   * Draws one picture. look: the view (a quaternion). turn, angle: the layer that is on its way. cube: 0 to 1, how much of a cube.
   * dim, glow, lift: for every piece from 0 to 1.
   */
  draw({ state, look, turn, angle = 0, cube = 0, dim, glow, lift, only }) {
    const { gl, at } = this, eye = matrix(look), layer = turn && times(eye, about(turn.axis, angle));
    const kinds = this.use(+(cube > 0)); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.uniform2f(at.fit, this.unit * 2 / this.width, this.unit * 2 / this.height); gl.uniform1f(at.cube, cube);
    state.forEach((piece, i) => {
      if (only && !only.includes(i)) return;
      const part = this.parts[i], outer = turn && moves(piece, turn) ? layer : eye, m = times(times(outer, piece.m), part.m);
      gl.uniformMatrix3fv(at.turn, false, [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]]);
      const p = place(piece), far = (lift?.[i] || 0) / Math.hypot(...p); gl.uniform3fv(at.shift, applied(outer, p.map(x => x * far)));
      gl.uniform3fv(at.colour, part.colour); gl.uniform1f(at.dim, dim?.[i] || 0); gl.uniform1f(at.glow, glow?.[i] || 0);
      gl.drawArrays(gl.TRIANGLES, ...kinds[part.kind]);
    });
  }
  /** Where a point of the puzzle ends up in the picture, in pixels. */
  spot(eye, point) {
    const [x, y, z] = applied(eye, point), near = AWAY / (AWAY - z) * this.unit;
    return [this.width / 2 + x * near, this.height / 2 - y * near];
  }
  /** The arrow of a turn: a bent line around the layer, on the side you can see, with its tip and its tail. */
  arrow(turn, look) {
    const eye = matrix(look), { axis } = turn, out = turn.layers.length > 1 || turn.layers[0] === 0 ? 0 : 1.3, radius = out ? 2.5 : 2.95;
    const you = [eye[6], eye[7], eye[8]], along = dot(you, axis); let a = you.map((x, i) => x - along * axis[i]);
    const l = Math.hypot(...a); a = a.map(x => x / l); const b = [axis[1] * a[2] - axis[2] * a[1], axis[2] * a[0] - axis[0] * a[2], axis[0] * a[1] - axis[1] * a[0]];
    const way = Math.sign(turn.angle), half = Math.abs(turn.quarters) === 2, reach = half ? 1.25 : .85;
    const on = t => [0, 1, 2].map(i => axis[i] * out + radius * (a[i] * Math.cos(t) + b[i] * Math.sin(t)));
    const line = Array.from({ length: 33 }, (_, i) => this.spot(eye, on(way * reach * (i / 16 - 1))));
    return { line, from: line[0], to: line[32], before: line[29] };
  }
}
