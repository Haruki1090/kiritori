/* 注釈エディタ：隠す。M モザイク → B ぼかし → S スポットライト。最後は ⌘Z で戻し、V で選択に戻る */
const ED = { x: 100, y: 40, w: 1000, h: 640 };
const HOME = [1120, 690];
const KEY_Y = 712;
const IMW = 640, IMH = 400;
let LAY = null;
/* 隠す対象の絵（架空のメールアドレスと番号） */
function card(c) {
  c.fillStyle = C.win; c.fillRect(0, 0, IMW, IMH);
  fillRR(c, 28, 24, 48, 48, 24, C.violet); fillRR(c, 90, 34, 150, 10, 5, C.bar3); fillRR(c, 90, 54, 96, 8, 4, C.bar2);
  fillRR(c, 36, 106, 64, 7, 3.5, C.bar3);
  text(c, 'hello@example.com', 36, 146, { size: 29, weight: 700 });
  fillRR(c, 36, 196, 64, 7, 3.5, C.bar3);
  text(c, 'No. 1234 5678 9012', 36, 236, { size: 29, weight: 700 });
  landscape(c, 396, 96, 208, 160, 4);
  lines(c, 36, 290, 568, 4, { seed: 7, gap: 22 });
}
function lay() {
  if (LAY) return LAY;
  const img = snap('ed-card', card, { x: 0, y: 0, w: IMW, h: IMH });
  const f = editorFrame(mk(4, 4).getContext('2d'), { ...ED, img });
  const s = f.area.w / IMW;
  LAY = { img, area: f.area, s, X: x => f.area.x + x * s, Y: y => f.area.y + y * s };
  return LAY;
}
const gone = (t, g) => 1 - P(t, g, g + .1);

const RM = { x: 26, y: 118, w: 300, h: 56 };    // モザイク
const RB = { x: 26, y: 208, w: 316, h: 56 };    // ぼかし
const RS = { x: 388, y: 88, w: 224, h: 176 };   // スポットライト
const UN0 = 5.2, UG = .25;
const undoAt = i => UN0 + i * UG;
const KEYS = [
  { at: .25, until: .85, keys: ['M'] }, { at: 1.95, until: 2.55, keys: ['B'] }, { at: 3.5, until: 4.1, keys: ['S'] },
  ...[0, 1, 2].map(i => ({ at: undoAt(i), until: undoAt(i) + UG + .2, keys: ['⌘', 'Z'] })),
  { at: 6.35, until: 6.9, keys: ['V'] },
];
const TOOLSEQ = [[0, 'select'], [.3, 'mosaic'], [2.0, 'blur'], [3.55, 'spotlight'], [6.4, 'select']];
const toolAt = t => { let r = 'select'; for (const [a, n] of TOOLSEQ) if (t >= a) r = n; return r; };

CLIP({
  dur: 7.4,
  world(ctx, t) {
    const L = lay(), { img, area, X, Y, s } = L;
    desktop(ctx, { wins: [], showDock: false, bar: { appTitle: 'Kiritori' } });
    editorFrame(ctx, { ...ED, tool: toolAt(t), img });
    const sr = (r, e) => ({ x: X(r.x), y: Y(r.y), w: r.w * s * e, h: r.h * s * e });
    const em = E.outCubic(P(t, .85, 1.65)), eb = E.outCubic(P(t, 2.5, 3.2)), es = E.outCubic(P(t, 4.05, 4.75));
    mosaic(ctx, img, area, sr(RM, em), { block: lerp(6, 14, em), p: gone(t, undoAt(2) + .03) });
    blurRegion(ctx, img, area, sr(RB, eb), { amount: 14, p: Math.max(.001, eb) * gone(t, undoAt(1) + .03) });
    spotlight(ctx, area, sr(RS, es), { a: .62, p: E.outCubic(P(t, 4.05, 4.4)) * gone(t, undoAt(0) + .03) });

    const tl = r => [X(r.x), Y(r.y)], br = r => [X(r.x + r.w), Y(r.y + r.h)];
    const cur = track(t, [
      [0, ...HOME], [.25, ...HOME], K([.75, ...tl(RM)], E.outCubic), [.85, ...tl(RM)], K([1.65, ...br(RM)], E.outCubic),
      K([2.4, ...tl(RB)], E.inOutCubic), [2.5, ...tl(RB)], K([3.2, ...br(RB)], E.outCubic),
      K([3.95, ...tl(RS)], E.inOutCubic), [4.05, ...tl(RS)], K([4.75, ...br(RS)], E.outCubic),
      K([5.4, 760, 560], E.inOutCubic), [6.2, 760, 560], K([6.9, ...HOME], E.inOutCubic), [7.4, ...HOME],
    ]);
    const drawing = (t > .85 && t < 1.65) || (t > 2.5 && t < 3.2) || (t > 4.05 && t < 4.75);
    cursor(ctx, cur[0], cur[1], { kind: t > .3 && t < 5.3 ? 'cross' : 'arrow', press: drawing ? 1 : 0 });
  },
  overlay(ctx, t) { keycaps(ctx, t, KEYS, { y: KEY_Y }); },
});
