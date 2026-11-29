/* 範囲を撮影：⌥⇧4 → 止まった画面の上でドラッグ → 離すと撮れて、隅にサムネイル */
const SEL = { x: 392, y: 168, w: 262, h: 156 };
const DESK = c => desktop(c);
const HOME = [760, 520];
CLIP({
  dur: 6.2,
  camera: t => track(t, [[0, 1, 600, 375], [1.25, 1, 600, 375], K([1.6, 1.22, 520, 300], E.inOutQuart), [2.8, 1.22, 520, 300], K([3.2, 1, 600, 375], E.inOutQuart)]),
  world(ctx, t) {
    DESK(ctx);
    const frozen = inout(t, .8, 2.8, .2, .05);
    const dragP = E.outCubic(P(t, 1.75, 2.7));
    const rect = { x: SEL.x, y: SEL.y, w: SEL.w * dragP, h: SEL.h * dragP };
    if (frozen > 0) withAlpha(ctx, frozen, () => { if (t < 1.75) dimOutside(ctx, null, .3); else selection(ctx, rect, { dim: .45 }); });
    const img = snap('desk', DESK, SEL);
    flash(ctx, t, 2.8, .3);
    thumbnail(ctx, t, img, { at: 2.8, from: SEL, out: 5.2 });
    const [cx, cy] = track(t, [[0, ...HOME], [.7, 600, 400], [1.6, SEL.x, SEL.y], [1.75, SEL.x, SEL.y], K([2.7, SEL.x + SEL.w, SEL.y + SEL.h], E.outCubic), [3.4, 700, 470], [5.4, 700, 470], [6.0, ...HOME]]);
    const cross = t > .85 && t < 2.8;
    cursor(ctx, cx, cy, { kind: cross ? 'cross' : 'arrow', press: t > 1.75 && t < 2.7 ? 1 : 0 });
  },
  overlay(ctx, t) { keycaps(ctx, t, [{ at: .6, until: 1.45, keys: ['⌥', '⇧', '4'] }]); },
});
