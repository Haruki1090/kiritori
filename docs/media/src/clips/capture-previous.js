/* 前回と同じ範囲を撮影：⌥⇧6 → 前回の枠が同じ位置に一瞬で出て撮れる。中身が変わった後にもう一度 → 2 枚目が 1 枚目の上に重なる */
const SEL = { x: 660, y: 380, w: 460, h: 210 };
const HOME = [470, 560];
/* chartContent の変形版：k=0 → 1 で棒の値と強調の棒が変わる */
function chartAnim(k) {
  return (ctx, x, y, w, h) => {
    const cw = (w - 28 * 2 - 16 * 2) / 3, cols = [C.accent, C.violet, C.teal];
    for (let i = 0; i < 3; i++) {
      const cx = x + 28 + i * (cw + 16);
      fillRR(ctx, cx, y + 22, cw, 74, 10, C.winTop); ctx.strokeStyle = C.winLine; ctx.lineWidth = 1; rr(ctx, cx + .5, y + 22.5, cw - 1, 73, 10); ctx.stroke();
      fillRR(ctx, cx + 14, y + 38, 54, 6, 3, C.bar3);
      fillRR(ctx, cx + 14, y + 56, 70 + i * 12 + k * (i === 0 ? 24 : 0), 16, 5, cols[i]);
    }
    const gx = x + 28, gy = y + 116, gw = w - 56, gh = h - 136;
    fillRR(ctx, gx, gy, gw, gh, 10, C.winTop);
    const n = 12, bw = gw / n;
    const va = i => .3 + .55 * (.5 + .5 * Math.sin(i * .9 + 1)) * (.7 + hash(i * 7) * .3);
    const vb = i => .3 + .55 * (.5 + .5 * Math.sin(i * .9 + 3.4)) * (.7 + hash(i * 5 + 3) * .3);
    const hi = k > .5 ? 3 : 8;
    for (let i = 0; i < n; i++) { const v = lerp(va(i), vb(i), k); fillRR(ctx, gx + i * bw + bw * .28, gy + gh - 16 - v * (gh - 40), bw * .44, v * (gh - 40), 4, i === hi ? C.accent : C.bar3); }
    ctx.strokeStyle = C.violet; ctx.lineWidth = 2.5; ctx.lineJoin = 'round'; ctx.beginPath();
    for (let i = 0; i < n; i++) { const v = .45 + .3 * Math.sin(i * .7 + 2.4 + k * 1.2); const px = gx + i * bw + bw / 2, py = gy + gh - 16 - v * (gh - 40); i ? ctx.lineTo(px, py) : ctx.moveTo(px, py); }
    ctx.stroke();
  };
}
const DESK = k => c => desktop(c, { wins: [WIN.doc, { ...WIN.chart, content: chartAnim(k) }] });
const K1 = t => E.inOutCubic(P(t, 3.0, 3.5)) * (1 - E.inOutCubic(P(t, 7.3, 7.8)));   // 最後に元へ戻してループにする

CLIP({
  dur: 8.0,
  world(ctx, t) {
    DESK(K1(t))(ctx);
    const fr = inout(t, 1.05, 1.4, .04, .1) + inout(t, 4.85, 5.2, .04, .1);
    if (fr > 0) withAlpha(ctx, Math.min(1, fr), () => selection(ctx, SEL, { dim: .3, label: false }));
    flash(ctx, t, 1.35, .3); flash(ctx, t, 5.15, .3);
    thumbnail(ctx, t, snap('shotA', DESK(0), SEL), { at: 1.35, from: SEL, out: 7.0 });
    thumbnail(ctx, t, snap('shotB', DESK(1), SEL), { at: 5.15, from: SEL, out: 7.1, offset: [14, -14] });
    cursor(ctx, HOME[0], HOME[1]);
  },
  overlay(ctx, t) {
    keycaps(ctx, t, [{ at: .4, until: 1.1, keys: ['⌥', '⇧', '6'] }, { at: 4.2, until: 4.9, keys: ['⌥', '⇧', '6'] }]);
  },
});
