/* ウィンドウを撮影：⌥⇧5 → カメラのカーソルで窓を選ぶ（乗せた窓が青く強調）→ クリックで撮れる */
const HOME = [470, 620];
const DOCP = [300, 300], CHP = [900, 430];
const CURK = [[0, ...HOME], [.7, ...HOME], K([1.5, ...DOCP], E.inOutCubic), [2.0, ...DOCP], K([2.6, ...CHP], E.inOutCubic), [5.0, ...CHP], K([5.8, ...HOME], E.inOutCubic)];
const inRect = (r, [x, y]) => x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h;
const firstT = (pred) => { for (let t = 0; t < 3; t += .01) if (pred(track(t, CURK))) return t; return 3; };
const T_DOC = firstT(p => inRect(WIN.doc, p)), T_CH = firstT(p => inRect(WIN.chart, p));
const SHOT = { x: WIN.chart.x - 36, y: WIN.chart.y - 36, w: WIN.chart.w + 72, h: WIN.chart.h + 72 };   // 影を含めた窓の絵
const shotDraw = c => { wallpaper(c); appWindow(c, { ...WIN.chart }); };
const CLICK = 3.0;

CLIP({
  dur: 6.2,
  world(ctx, t) {
    const inDoc = E.outCubic(P(t, T_DOC, T_DOC + .15)), inCh = E.outCubic(P(t, T_CH, T_CH + .15)), gone = 1 - E.outCubic(P(t, CLICK, CLICK + .1));
    wallpaper(ctx);
    appWindow(ctx, { ...WIN.doc, active: false, highlight: inDoc * (1 - inCh) * gone });
    appWindow(ctx, { ...WIN.chart, highlight: inCh * gone });
    dock(ctx); menubar(ctx);
    const img = snap('chartwin', shotDraw, SHOT);
    flash(ctx, t, CLICK, .3);
    thumbnail(ctx, t, img, { at: CLICK, from: SHOT, out: 5.2 });
    const [cx, cy] = track(t, CURK);
    const cam = t > .55 && t < CLICK + .05;
    ripple(ctx, t, CHP[0], CHP[1], CLICK);
    cursor(ctx, cx, cy, { kind: cam ? 'camera' : 'arrow', press: t > CLICK && t < CLICK + .2 ? 1 : 0 });
  },
  overlay(ctx, t) { keycaps(ctx, t, [{ at: .3, until: 1.1, keys: ['⌥', '⇧', '5'] }]); },
});
