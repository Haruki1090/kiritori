/* 起動する：メニューバーにアイコンが現れる → 画面収録の許可の窓で toggle をオン → 窓が閉じて最初の状態に戻る */
const HOME = [1010, 340];
const PW = { x: 560, y: 84, w: 420, h: 196 };
const ROW2 = PW.y + 37 + 96;                                 // Kiritori の行の上端
const TOG = { x: PW.x + PW.w - 68, y: ROW2 + 13 };          // toggle の左上
const TOGC = [TOG.x + 19, TOG.y + 11];

function permContent(on) {
  return (c, x, y, w, h) => {
    fillRR(c, x + 22, y + 16, 150, 8, 4, C.bar3);
    const row = (ry, col) => {
      fillRR(c, x + 16, ry, w - 32, 48, 10, C.winTop);
      c.strokeStyle = C.winLine; c.lineWidth = 1; rr(c, x + 16.5, ry + .5, w - 33, 47, 10); c.stroke();
      fillRR(c, x + 30, ry + 10, 28, 28, 8, col);
    };
    row(y + 40, C.violet);
    fillRR(c, x + 70, y + 40 + 20, 96, 8, 4, C.bar3);
    toggle(c, x + w - 68, y + 40 + 13, 1);
    row(y + 96, C.accent);
    viewfinder(c, x + 44, y + 96 + 24, 16, '#fff', 1.6);
    text(c, 'Kiritori', x + 70, y + 96 + 24.5, { size: 14.5, weight: 600 });
    toggle(c, x + w - 68, y + 96 + 13, on);
  };
}

CLIP({
  dur: 5.8,
  camera: () => [1.8, 840, 208],
  world(ctx, t) {
    desktop(ctx, { bar: { iconOn: false } });
    // アイコンが弾んで現れ、周りに淡い輪
    const s = t < .45 ? 0 : spring(t - .45, 1.2, 8) * (1 - E.inCubic(P(t, 4.8, 5.1)));
    if (s > .001) { ctx.save(); ctx.translate(MB_ICON.x, MB_ICON.y); ctx.scale(s, s); viewfinder(ctx, 0, 0, 15); ctx.restore(); }
    const rp = P(t, .55, 1.15);
    if (rp > 0 && rp < 1) withAlpha(ctx, (1 - rp) * .55, () => { ctx.strokeStyle = C.accent; ctx.lineWidth = 1.6; ctx.beginPath(); ctx.arc(MB_ICON.x, MB_ICON.y, lerp(9, 24, E.outCubic(rp)), 0, TAU); ctx.stroke(); });
    // 画面収録の許可の窓
    const wa = inout(t, 1.5, 4.2, .35, .3);
    if (wa > 0) {
      const on = E.outCubic(P(t, 2.85, 3.1));
      appWindow(ctx, { ...PW, alpha: wa, scale: lerp(.95, 1, wa), content: permContent(on) });
    }
    // カーソル
    const [cx, cy] = track(t, [[0, ...HOME], [1.9, ...HOME], K([2.7, ...TOGC], E.inOutCubic), [3.6, ...TOGC], [4.5, ...HOME]]);
    ripple(ctx, t, TOGC[0], TOGC[1], 2.8);
    cursor(ctx, cx, cy, { press: t > 2.75 && t < 2.95 ? 1 : 0 });
  },
});
