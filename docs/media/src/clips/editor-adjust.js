/* 注釈エディタ：直す。矢印をクリックして選ぶ → ドラッグで移動 → ハンドルで変形 → 色を黄色に → ⌘Z で 3 手戻す */
const ED = { x: 100, y: 40, w: 1000, h: 640 };
const HOME = [1120, 690];
const KEY_Y = 712;
const IMW = 640, IMH = 400;
let LAY = null;
function lay() {
  if (LAY) return LAY;
  const img = snap('ed-doc', c => { c.fillStyle = C.win; c.fillRect(0, 0, IMW, IMH); docContent(c, 0, 0, IMW, IMH); }, { x: 0, y: 0, w: IMW, h: IMH });
  const f = editorFrame(mk(4, 4).getContext('2d'), { ...ED, img });
  const s = f.area.w / IMW;
  LAY = { img, area: f.area, s, X: x => f.area.x + x * s, Y: y => f.area.y + y * s, swatchPos: f.swatchPos };
  return LAY;
}
const pk = (t, at, d = .14) => t >= at && t < at + d ? 1 : 0;

const A0 = [230, 262], A1 = [340, 172], MV = [40, -28], TV = [45, 30];
const UC = 4.8, UT = 5.05, UM = 5.3, UG = .25;
const KEYS = [UC, UT, UM].map(a => ({ at: a, until: a + UG + .2, keys: ['⌘', 'Z'] }));
const BLANK = [330, 366];   // 絵の中の何もない所（選択を外すクリック）
const CLICK0 = .9, YEL = 3.9, DESEL = 6.0;

/* 矢印の今の状態（絵の座標） */
function st(t) {
  const mv = E.inOutCubic(P(t, 1.25, 1.95)) * (1 - E.outCubic(P(t, UM, UM + .15)));
  const tr = E.inOutCubic(P(t, 2.45, 3.1)) * (1 - E.outCubic(P(t, UT, UT + .15)));
  return {
    a: [A0[0] + MV[0] * mv, A0[1] + MV[1] * mv],
    b: [A1[0] + MV[0] * mv + TV[0] * tr, A1[1] + MV[1] * mv + TV[1] * tr],
    col: t >= YEL && t < UC ? C.yellow : C.red,
  };
}
const handleOf = s => [Math.max(s.a[0], s.b[0]) + 6, Math.min(s.a[1], s.b[1]) - 6];

CLIP({
  dur: 7.2,
  world(ctx, t) {
    const L = lay(), { img, X, Y, s: sc } = L;
    const S = st(t);
    desktop(ctx, { wins: [], showDock: false, bar: { appTitle: 'Kiritori' } });
    editorFrame(ctx, { ...ED, tool: 'select', color: S.col, img });
    const ax = [X(S.a[0]), Y(S.a[1])], bx = [X(S.b[0]), Y(S.b[1])];
    ctx.save(); ctx.beginPath(); ctx.rect(L.area.x, L.area.y, L.area.w, L.area.h); ctx.clip();
    arrowShape(ctx, ax[0], ax[1], bx[0], bx[1], { col: S.col, w: 6.5 });
    ctx.restore();
    const sel = E.outCubic(P(t, CLICK0, CLICK0 + .2)) * (1 - P(t, DESEL, DESEL + .12));
    if (sel > 0) selBox(ctx, { x: Math.min(ax[0], bx[0]), y: Math.min(ax[1], bx[1]), w: Math.abs(ax[0] - bx[0]), h: Math.abs(ax[1] - bx[1]) }, sel);

    // カーソル
    const body = [X((A0[0] + A1[0]) / 2), Y((A0[1] + A1[1]) / 2)];
    const mvE = E.inOutCubic(P(t, 1.25, 1.95));
    const bodyEnd = [body[0] + MV[0] * sc, body[1] + MV[1] * sc];
    const h0 = handleOf({ a: [A0[0] + MV[0], A0[1] + MV[1]], b: [A1[0] + MV[0], A1[1] + MV[1]] }), h0s = [X(h0[0]), Y(h0[1])];
    const h1 = handleOf({ a: [A0[0] + MV[0], A0[1] + MV[1]], b: [A1[0] + MV[0] + TV[0], A1[1] + MV[1] + TV[1]] }), h1s = [X(h1[0]), Y(h1[1])];
    const sw = L.swatchPos(C.yellow), bl = [X(BLANK[0]), Y(BLANK[1])];
    let cur;
    if (t < 1.25) cur = track(t, [[0, ...HOME], [.3, ...HOME], K([.85, ...body], E.outCubic), [1.25, ...body]]);
    else if (t < 1.95) cur = [lerp(body[0], bodyEnd[0], mvE), lerp(body[1], bodyEnd[1], mvE)];
    else if (t < 2.45) cur = track(t, [[1.95, ...bodyEnd], K([2.35, ...h0s], E.inOutCubic), [2.45, ...h0s]]);
    else if (t < 3.1) { const hh = handleOf(S); cur = [X(hh[0]), Y(hh[1])]; }
    else cur = track(t, [[3.1, ...h1s], K([3.85, ...sw], E.inOutCubic), [3.95, ...sw], K([4.6, ...bl], E.inOutCubic), [6.0, ...bl], K([6.7, ...HOME], E.inOutCubic), [7.2, ...HOME]]);
    const press = (t > 1.25 && t < 1.95) || (t > 2.45 && t < 3.1) ? 1 : Math.max(pk(t, CLICK0), pk(t, YEL), pk(t, DESEL));
    ripple(ctx, t, body[0], body[1], CLICK0);
    ripple(ctx, t, sw[0], sw[1], YEL);
    ripple(ctx, t, bl[0], bl[1], DESEL);
    cursor(ctx, cur[0], cur[1], { kind: 'arrow', press });
  },
  overlay(ctx, t) { keycaps(ctx, t, KEYS, { y: KEY_Y }); },
});
