/* 全画面を撮影：⌥⇧3 → シャッターの光 → 画面全体の絵が縮んで隅のサムネイルになる */
const FULL = { x: 0, y: 0, w: LW, h: LH };
const DESK = c => desktop(c);
const HOME = [470, 560];
CLIP({
  dur: 5.0,
  world(ctx, t) {
    DESK(ctx);
    const img = snap('full', DESK, FULL);
    flash(ctx, t, 1.2, .5);
    thumbnail(ctx, t, img, { at: 1.2, from: FULL, out: 3.9 });
    const [cx, cy] = track(t, [[0, ...HOME], [4.6, ...HOME]]);
    cursor(ctx, cx, cy);
  },
  overlay(ctx, t) { keycaps(ctx, t, [{ at: .4, until: 1.15, keys: ['⌥', '⇧', '3'] }]); },
});
