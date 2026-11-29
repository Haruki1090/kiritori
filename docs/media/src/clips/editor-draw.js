/* 注釈エディタ：描く。A 矢印 → R 四角 → T 文字 → N 番号。最後は ⌘Z で全部戻し、V で選択に戻る */
const ED = { x: 100, y: 40, w: 1000, h: 640 };
const HOME = [1120, 690];
const KEY_Y = 712;
const IMW = 640, IMH = 400;
let LAY = null;
function lay() {
  if (LAY) return LAY;
  const img = snap('ed-chart', c => { c.fillStyle = C.win; c.fillRect(0, 0, IMW, IMH); chartContent(c, 0, 0, IMW, IMH); }, { x: 0, y: 0, w: IMW, h: IMH });
  const f = editorFrame(mk(4, 4).getContext('2d'), { ...ED, img });
  const s = f.area.w / IMW;
  const X = x => f.area.x + x * s, Y = y => f.area.y + y * s;
  const bar = i => { const v = .3 + .55 * (.5 + .5 * Math.sin(i * .9 + 1)) * (.7 + hash(i * 7) * .3); return [28 + i * 584 / 12 + 584 / 24, 116 + 264 - 16 - v * 224]; };
  const b8 = bar(8);
  LAY = { img, area: f.area, s, X, Y, bar, a: [X(585), Y(120)], b: [X(b8[0] + 4), Y(b8[1] - 6)] };
  return LAY;
}
const pk = (t, at, d = .14) => t >= at && t < at + d ? 1 : 0;
const gone = (t, g) => 1 - P(t, g, g + .1);   // ⌘Z で消える（1 手ずつ）

const UNDO0 = 5.3, UNDO_G = .2;
const undoAt = i => UNDO0 + i * UNDO_G;
const KEYS = [
  { at: .2, until: .8, keys: ['A'] }, { at: 1.35, until: 1.95, keys: ['R'] }, { at: 2.4, until: 3.0, keys: ['T'] },
  { at: 3.65, until: 4.15, keys: ['Esc'] }, { at: 4.25, until: 4.85, keys: ['N'] },
  ...[0, 1, 2, 3, 4, 5].map(i => ({ at: undoAt(i), until: undoAt(i) + UNDO_G + .2, keys: ['⌘', 'Z'] })),
  { at: 6.85, until: 7.4, keys: ['V'] },
];
const TOOLSEQ = [[0, 'select'], [.25, 'arrow'], [1.4, 'rect'], [2.45, 'text'], [4.3, 'counter'], [6.9, 'select']];
const toolAt = t => { let r = 'select'; for (const [a, n] of TOOLSEQ) if (t >= a) r = n; return r; };

CLIP({
  dur: 8.0,
  world(ctx, t) {
    const L = lay(), { img, s, X, Y } = L;
    desktop(ctx, { wins: [], showDock: false, bar: { appTitle: 'Kiritori' } });
    editorFrame(ctx, { ...ED, tool: toolAt(t), img });
    const clip = () => { ctx.save(); ctx.beginPath(); ctx.rect(L.area.x, L.area.y, L.area.w, L.area.h); ctx.clip(); };

    // 矢印（.75–1.25 でドラッグ）
    const ap = E.outCubic(P(t, .75, 1.25)), ag = gone(t, undoAt(5) + .03);
    // 四角（1.85–2.3 で一周）
    const rp = E.inOutCubic(P(t, 1.85, 2.4)), rg = gone(t, undoAt(4) + .03);
    const RC = { x: X(222), y: Y(14), w: 196 * s, h: 88 * s };
    // 文字
    const TX = [X(36), Y(146)], tn = clamp(Math.floor((t - 3.0) / .05), 0, 10), tg = gone(t, undoAt(3) + .03);
    // 番号
    const cb = [1, 4, 6].map(i => { const [bx, by] = L.bar(i); return [X(bx), Y(by) - 22 * s]; });
    const cat = [4.55, 4.8, 5.05];

    clip();
    withAlpha(ctx, ag, () => arrowShape(ctx, L.a[0], L.a[1], L.b[0], L.b[1], { w: 6.5, p: ap }));
    withAlpha(ctx, rg, () => rectShape(ctx, RC, { w: 3.5, p: rp }));
    withAlpha(ctx, tg, () => { if (t > 2.9) labelText(ctx, 'Check this', TX[0], TX[1], { n: tn, caret: t < 3.7 }); });
    cb.forEach((p, i) => { const sc = Math.max(0, spring(t - cat[i], 1.5, 8)) * gone(t, undoAt(2 - i) + .03); if (t >= cat[i]) counterBadge(ctx, p[0], p[1], i + 1, { s: sc }); });
    ctx.restore();

    // カーソル
    const rS = [X(222), Y(14)], rE = [X(418), Y(102)];
    const cur = track(t, [
      [0, ...HOME], [.2, ...HOME], K([.65, ...L.a], E.outCubic), [.75, ...L.a], K([1.25, ...L.b], E.outCubic),
      K([1.8, ...rS], E.outCubic), [1.85, ...rS], K([2.4, ...rE], E.outCubic),
      K([2.85, ...TX], E.outCubic), [3.7, ...TX],
      K([4.5, ...cb[0]], E.outCubic), [4.58, ...cb[0]], K([4.75, ...cb[1]], E.outCubic), [4.83, ...cb[1]], K([5.0, ...cb[2]], E.outCubic), [5.08, ...cb[2]],
      K([5.5, ...HOME], E.inOutCubic), [8.0, ...HOME],
    ]);
    const drawing = t < 6.9 && t > .3;
    const press = (t > .75 && t < 1.25) || (t > 1.85 && t < 2.4) ? 1 : Math.max(pk(t, 2.85), cat.reduce((m, a) => Math.max(m, pk(t, a)), 0));
    ripple(ctx, t, TX[0], TX[1], 2.85);
    cat.forEach((a, i) => ripple(ctx, t, cb[i][0], cb[i][1], a));
    cursor(ctx, cur[0], cur[1], { kind: drawing && t < 5.3 ? 'cross' : 'arrow', press });
  },
  overlay(ctx, t) { keycaps(ctx, t, KEYS, { y: KEY_Y }); },
});
