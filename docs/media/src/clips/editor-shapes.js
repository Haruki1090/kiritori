/* 注釈エディタ：残りの道具。L 線 → O 楕円 → F 塗り四角 → P ペン → H 蛍光ペン。最後は ⌘Z で全部戻し、V で選択に戻る */
const ED = { x: 100, y: 40, w: 1000, h: 640 };
const HOME = [1120, 690];
const KEY_Y = 712;
const IMW = 640, IMH = 400;
const PARA = { x: 28, y: 92, w: 300, n: 6, gap: 16, h: 7, seed: 11 };
let LAY = null;

/* 撮った絵：見出し・段落・風景・本文・カード（塗り四角で隠す先） */
function shapesDoc(c) {
  c.fillStyle = C.win; c.fillRect(0, 0, IMW, IMH);
  text(c, 'Quarterly notes', 28, 34, { size: 20, weight: 700 });
  lines(c, 28, 62, 180, 1, { col: C.bar, h: 6 });
  lines(c, PARA.x, PARA.y, PARA.w, PARA.n, { seed: PARA.seed });
  landscape(c, 371, 88, 230, 118, 2);
  lines(c, 28, 232, 584, 3, { seed: 5 });
  fillRR(c, 28, 296, 584, 64, 10, C.bar);
  fillRR(c, 44, 312, 32, 32, 8, C.accent);
  lines(c, 90, 316, 260, 2, { gap: 14, col: C.bar3, seed: 9 });
}
/* 段落の各行の幅（lines() と同じ乱数） */
function paraWidths() { const r = rng(PARA.seed); return Array.from({ length: PARA.n }, (_, i) => i === PARA.n - 1 ? PARA.w * .55 : PARA.w * (.82 + r() * .18)); }

/* Catmull-Rom でなめらかにした折れ線に直す */
function spline(pts, seg = 14) {
  const out = [], n = pts.length;
  for (let i = 0; i < n - 1; i++) {
    const p0 = pts[Math.max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[Math.min(i + 2, n - 1)];
    for (let k = 0; k < seg; k++) {
      const u = k / seg, u2 = u * u, u3 = u2 * u;
      out.push([0, 1].map(d => .5 * (2 * p1[d] + (-p0[d] + p2[d]) * u + (2 * p0[d] - 5 * p1[d] + 4 * p2[d] - p3[d]) * u2 + (-p0[d] + 3 * p1[d] - 3 * p2[d] + p3[d]) * u3)));
    }
  }
  out.push(pts[n - 1].slice());
  return out;
}
/* 折れ線の先頭から全長の p 割まで。{ pts, end } を返す */
function polyUpTo(poly, p) {
  let total = 0; for (let i = 1; i < poly.length; i++) total += Math.hypot(poly[i][0] - poly[i - 1][0], poly[i][1] - poly[i - 1][1]);
  let want = total * clamp(p), acc = 0; const pts = [poly[0]];
  for (let i = 1; i < poly.length; i++) {
    const d = Math.hypot(poly[i][0] - poly[i - 1][0], poly[i][1] - poly[i - 1][1]);
    if (acc + d >= want) { const f = d ? (want - acc) / d : 0; pts.push([lerp(poly[i - 1][0], poly[i][0], f), lerp(poly[i - 1][1], poly[i][1], f)]); return { pts, end: pts[pts.length - 1] }; }
    acc += d; pts.push(poly[i]);
  }
  return { pts, end: poly[poly.length - 1] };
}
function strokePts(ctx, pts) { ctx.beginPath(); pts.forEach((q, i) => i ? ctx.lineTo(q[0], q[1]) : ctx.moveTo(q[0], q[1])); ctx.stroke(); }

/* 線 */
function lineShape(ctx, x1, y1, x2, y2, { col = C.red, w = 5, p = 1 } = {}) {
  if (p <= 0) return; ctx.save(); shadow(ctx, 4, 1, .25);
  ctx.strokeStyle = col; ctx.lineWidth = w; ctx.lineCap = 'round';
  ctx.beginPath(); ctx.moveTo(x1, y1); ctx.lineTo(lerp(x1, x2, p), lerp(y1, y2, p)); ctx.stroke(); noShadow(ctx); ctx.restore();
}
/* ペン：なめらかな曲線が描いた順に伸びる */
function penShape(ctx, poly, { col = C.red, w = 4.5, p = 1 } = {}) {
  if (p <= 0) return; ctx.save(); shadow(ctx, 4, 1, .25);
  ctx.strokeStyle = col; ctx.lineWidth = w; ctx.lineCap = 'round'; ctx.lineJoin = 'round';
  strokePts(ctx, polyUpTo(poly, p).pts); noShadow(ctx); ctx.restore();
}
/* 蛍光ペン：太く半透明の帯。1 本の線として塗るので、重なっても濃くならない */
function highlightShape(ctx, poly, { col = 'rgba(255,201,77,.6)', w = 22, p = 1 } = {}) {
  if (p <= 0) return; ctx.save();
  ctx.globalCompositeOperation = 'screen'; ctx.strokeStyle = col; ctx.lineWidth = w; ctx.lineCap = 'butt'; ctx.lineJoin = 'round';
  strokePts(ctx, polyUpTo(poly, p).pts); ctx.restore();
}

function lay() {
  if (LAY) return LAY;
  const img = snap('ed-shapes', shapesDoc, { x: 0, y: 0, w: IMW, h: IMH });
  const f = editorFrame(mk(4, 4).getContext('2d'), { ...ED, img });
  const s = f.area.w / IMW;
  const X = x => f.area.x + x * s, Y = y => f.area.y + y * s;
  const pt = (x, y) => [X(x), Y(y)];
  const widths = paraWidths(), hy = PARA.y + PARA.gap + PARA.h / 2;   // 蛍光ペンでなぞる行（2 行目）の中心
  LAY = {
    img, area: f.area, s, X, Y,
    ln: [pt(24, 190), pt(334, 184)],
    el: { x: X(466), y: Y(104), w: 120 * s, h: 86 * s },
    fl: { x: X(44), y: Y(304), w: 340 * s, h: 48 * s },
    pen: spline([[276, 58], [304, 22], [334, 56], [364, 20], [394, 54], [426, 24], [454, 50], [476, 30], [506, 22], [524, 38], [510, 58], [490, 46], [502, 30]].map(([x, y]) => pt(x, y))),
    hl: spline([pt(22, hy), pt(28 + widths[1] + 6, hy + 1)], 20).map(([x, y], i) => [x, y + Math.sin(i * .5) * 1.1 * s]),
  };
  return LAY;
}
const gone = (t, g) => 1 - P(t, g, g + .1);   // ⌘Z で消える（1 手ずつ）

/* ドラッグの時間 [開始, 終了] */
const D = { ln: [.65, 1.1], el: [1.75, 2.3], fl: [2.95, 3.35], pen: [4.0, 4.8], hl: [5.4, 5.95] };
const UNDO0 = 6.15, UNDO_G = .17;
const undoAt = i => UNDO0 + i * UNDO_G;
const KEYS = [
  { at: .15, until: .7, keys: ['L'] }, { at: 1.2, until: 1.75, keys: ['O'] }, { at: 2.4, until: 2.95, keys: ['F'] },
  { at: 3.45, until: 4.0, keys: ['P'] }, { at: 4.9, until: 5.45, keys: ['H'] },
  ...[0, 1, 2, 3, 4].map(i => ({ at: undoAt(i), until: undoAt(i) + UNDO_G + .2, keys: ['⌘', 'Z'] })),
  { at: 7.15, until: 7.65, keys: ['V'] },
];
const TOOLSEQ = [[0, 'select', C.red], [.2, 'line', C.red], [1.25, 'ellipse', C.red], [2.45, 'rectFill', C.red], [3.5, 'pen', C.red], [4.95, 'highlighter', C.yellow], [7.2, 'select', C.red]];
const toolAt = t => { let r = TOOLSEQ[0]; for (const e of TOOLSEQ) if (t >= e[0]) r = e; return r; };

CLIP({
  dur: 7.9,
  world(ctx, t) {
    const L = lay(), { img, X, Y } = L, [, tool, color] = toolAt(t);
    desktop(ctx, { wins: [], showDock: false, bar: { appTitle: 'Kiritori' } });
    editorFrame(ctx, { ...ED, tool, color, img });

    const prog = (k, e = E.outCubic) => e(P(t, D[k][0], D[k][1]));
    clipTo(ctx, L.area);
    // 線
    withAlpha(ctx, gone(t, undoAt(4) + .03), () => lineShape(ctx, L.ln[0][0], L.ln[0][1], L.ln[1][0], L.ln[1][1], { p: prog('ln') }));
    // 楕円（一周）
    withAlpha(ctx, gone(t, undoAt(3) + .03), () => ellipseShape(ctx, L.el, { w: 4, p: prog('el', E.inOutCubic) }));
    // 塗り四角（隠す）
    const fp = prog('fl');
    withAlpha(ctx, gone(t, undoAt(2) + .03), () => rectShape(ctx, { x: L.fl.x, y: L.fl.y, w: L.fl.w * fp, h: L.fl.h * fp }, { fill: true, radius: 5 }));
    // ペン
    withAlpha(ctx, gone(t, undoAt(1) + .03), () => penShape(ctx, L.pen, { p: prog('pen', E.inOutCubic) }));
    // 蛍光ペン
    withAlpha(ctx, gone(t, undoAt(0) + .03), () => highlightShape(ctx, L.hl, { w: 22 * L.s, p: prog('hl', E.inOutCubic) }));
    ctx.restore();

    // カーソル
    const fS = [L.fl.x, L.fl.y], fE = [L.fl.x + L.fl.w, L.fl.y + L.fl.h], eS = [L.el.x, L.el.y], eE = [L.el.x + L.el.w, L.el.y + L.el.h];
    const penP = polyUpTo(L.pen, prog('pen', E.inOutCubic)).end, hlE = L.hl[L.hl.length - 1];
    let cur = track(t, [
      [0, ...HOME], [.15, ...HOME], K([.6, ...L.ln[0]], E.outCubic), [D.ln[0], ...L.ln[0]], K([D.ln[1], ...L.ln[1]], E.outCubic),
      K([1.7, ...eS], E.outCubic), [D.el[0], ...eS], K([D.el[1], ...eE], E.outCubic),
      K([2.9, ...fS], E.outCubic), [D.fl[0], ...fS], K([D.fl[1], ...fE], E.outCubic),
      K([3.95, ...L.pen[0]], E.outCubic), [D.pen[0], ...L.pen[0]],
      [D.pen[1], ...L.pen[L.pen.length - 1]], K([5.35, ...L.hl[0]], E.outCubic), [D.hl[0], ...L.hl[0]], K([D.hl[1], ...hlE], E.outCubic),
      [6.0, ...hlE], K([7.0, ...HOME], E.inOutCubic), [7.9, ...HOME],
    ]);
    if (t >= D.pen[0] && t <= D.pen[1]) cur = penP;
    if (t >= D.hl[0] && t <= D.hl[1]) cur = polyUpTo(L.hl, prog('hl', E.inOutCubic)).end;
    const drawing = t > .4 && t < 6.0;
    const press = Object.values(D).some(([a, b]) => t > a && t < b) ? 1 : 0;
    cursor(ctx, cur[0], cur[1], { kind: drawing ? 'cross' : 'arrow', press });
  },
  overlay(ctx, t) { keycaps(ctx, t, KEYS, { y: KEY_Y }); },
});

function clipTo(ctx, a) { ctx.save(); ctx.beginPath(); ctx.rect(a.x, a.y, a.w, a.h); ctx.clip(); }
