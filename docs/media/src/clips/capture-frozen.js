/* 開いているメニューも撮れる：プルダウンを開いたまま ⌥⇧4 → 画面が止まる → メニューを含む範囲をドラッグして撮る */
const HOME = [470, 560];
const BTN = [630, 127];                                   // doc の窓の「…」ボタン
const ITEMS = ['複製', '名前を変更', { sep: true }, '共有…', '書き出す…'];
const MX = BTN[0] + 14, MY = BTN[1] + 21;                  // メニューの右上
const A0 = [416, 136], B0 = [664, 292];                    // メニューを囲む範囲
const SEL = { x: A0[0], y: A0[1], w: B0[0] - A0[0], h: B0[1] - A0[1] };

const docWin = on => ({
  ...WIN.doc, content: (c, x, y, w, h) => {
    docContent(c, x, y, w, h);
    fillRR(c, x + w - 48, y + 14, 28, 28, 8, on ? C.bar3 : C.bar2);
    for (let i = -1; i <= 1; i++) { c.fillStyle = C.text; c.beginPath(); c.arc(x + w - 34 + i * 7, y + 28, 1.8, 0, TAU); c.fill(); }
  },
});
const HOVER = 1;

CLIP({
  dur: 7.6,
  world(ctx, t) {
    const openP = P(t, 1.3, 1.75), a = E.outCubic(P(t, 1.3, 1.45)) * (1 - E.inCubic(P(t, 5.9, 6.15)));
    const hover = t < 1.8 ? -1 : track(t, [[1.8, 0], K([2.2, HOVER], E.inOutCubic)])[0];
    desktop(ctx, { wins: [WIN.chart, docWin(a > 0)] });
    const geo = menu(ctx, MX, MY, ITEMS, { p: 0, align: 'right' });
    withAlpha(ctx, a, () => menu(ctx, MX, MY, ITEMS, { hover, p: openP, align: 'right' }));
    // 止まった画面
    const frozen = inout(t, 3.4, 4.8, .12, .05);
    const dragP = E.outCubic(P(t, 3.9, 4.7));
    const rect = { x: SEL.x, y: SEL.y, w: SEL.w * dragP, h: SEL.h * dragP };
    if (frozen > 0) withAlpha(ctx, frozen, () => selection(ctx, rect, { dim: .45 }));
    // 撮った絵：開いたメニューつきの画面から切り出す
    const img = snap('frozen', c => { desktop(c, { wins: [WIN.chart, docWin(true)] }); menu(c, MX, MY, ITEMS, { hover: HOVER, align: 'right' }); }, SEL);
    flash(ctx, t, 4.8, .3);
    thumbnail(ctx, t, img, { at: 4.8, from: SEL, out: 6.7 });
    const iy = geo.ys[HOVER];
    const [cx, cy] = track(t, [[0, ...HOME], [.5, ...HOME], K([1.2, ...BTN], E.inOutCubic), [1.5, ...BTN], K([2.2, MX - 100, iy], E.inOutCubic), [3.2, MX - 100, iy], K([3.8, ...A0], E.inOutCubic), [3.9, ...A0], K([4.7, ...B0], E.outCubic), [5.2, 700, 470], [6.2, 700, 470], [7.0, ...HOME]]);
    const cross = t > 3.45 && t < 4.8;
    ripple(ctx, t, BTN[0], BTN[1], 1.25);
    cursor(ctx, cx, cy, { kind: cross ? 'cross' : 'arrow', press: (t > 1.2 && t < 1.4) || (t > 3.9 && t < 4.7) ? 1 : 0 });
  },
  overlay(ctx, t) { keycaps(ctx, t, [{ at: 2.6, until: 3.4, keys: ['⌥', '⇧', '4'] }]); },
});
