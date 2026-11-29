/* サムネイルのボタンとキー：カーソルを載せるとボタン → コピー → ⌘S で保存 → × で閉じる */
(() => {
  const SEL = { x: 392, y: 168, w: 262, h: 156 };
  const DESK = c => desktop(c);
  const HOME = [760, 520];
  const AT = .15;
  /* ボタンの上に重ねる「済んだ」の札 */
  const done = (ctx, t, cx, cy, a, b) => {
    const k = inout(t, a, b, .12, .2); if (k <= 0) return;
    withAlpha(ctx, k, () => {
      const s = lerp(.8, 1, spring(t - a, 1.4, 10));
      ctx.save(); ctx.translate(cx, cy); ctx.scale(s, s);
      fillRR(ctx, -39, -14, 78, 28, 14, C.bar3);
      glyph(ctx, 'check', 0, 0, 14, C.green, 2.2);
      ctx.restore();
    });
  };
  CLIP({
    dur: 6.9,
    camera: t => track(t, [[0, 1, 600, 375], [.9, 1, 600, 375], K([1.3, 2, 300, 562], E.inOutQuart), [5.8, 2, 300, 562], K([6.2, 1, 600, 375], E.inOutQuart)]),
    world(ctx, t) {
      DESK(ctx);
      const img = snap('desk', DESK, SEL);
      const hover = Math.min(E.outCubic(P(t, 1.15, 1.4)), 1 - P(t, 5.2, 5.5));
      const pressed = t >= 1.8 && t < 1.95 ? 'コピー' : t >= 3.4 && t < 3.55 ? '保存' : t >= 5.0 && t < 5.15 ? 'close' : null;
      const r = thumbnail(ctx, t, img, { at: AT, hover, pressed, out: 5.15 });
      // サムネイルが左下に落ち着いたあとの位置（ボタンの座標の基準）
      const base = thumbRect(img), bx = base.x + base.w / 2, by = base.y + base.h / 2;
      if (r) {
        const dx = r.x - base.x;
        done(ctx, t, bx + dx, by - 18, 1.95, 3.0);
        done(ctx, t, bx + dx, by + 18, 3.55, 4.6);
      }
      const [cx, cy] = track(t, [[0, ...HOME], [.5, ...HOME], K([1.3, bx + 12, by + 4], E.outCubic), [1.5, bx + 12, by + 4], K([1.75, bx, by - 18], E.inOutCubic), [2.1, bx, by - 18], K([2.7, bx + 30, by + 8], E.inOutCubic), [4.4, bx + 30, by + 8], K([4.95, base.x + 18, base.y + 18], E.inOutCubic), [5.3, base.x + 18, base.y + 18], K([6.3, ...HOME], E.inOutCubic)]);
      ripple(ctx, t, bx, by - 18, 1.8); ripple(ctx, t, base.x + 18, base.y + 18, 5.0);
      cursor(ctx, cx, cy, { press: (t >= 1.8 && t < 1.95) || (t >= 5.0 && t < 5.15) ? 1 : 0 });
    },
    overlay(ctx, t) { keycaps(ctx, t, [{ at: 3.2, until: 4.1, keys: ['⌘', 'S'] }], { y: LH - 70 }); },
  });
})();
