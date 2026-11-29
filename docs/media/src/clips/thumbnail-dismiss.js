/* 2 本指のスワイプでサムネイルを閉じる → メニューの「閉じたサムネイルを戻す」で戻す */
(() => {
  const SEL = { x: 392, y: 168, w: 262, h: 156 };
  const HOME = [760, 520];
  const ITEMS = kiritoriMenu();
  const TARGET = menuIndex(ITEMS, '閉じたサムネイルを戻す');
  const finger = (ctx, x, y, a, s = 1) => withAlpha(ctx, a, () => {
    ctx.save(); ctx.translate(x, y); ctx.scale(s, s);
    ctx.fillStyle = 'rgba(255,255,255,.3)'; ctx.beginPath(); ctx.arc(0, 0, 13, 0, TAU); ctx.fill();
    ctx.strokeStyle = 'rgba(255,255,255,.75)'; ctx.lineWidth = 1.5; ctx.stroke(); ctx.restore();
  });
  CLIP({
    dur: 7.8,
    world(ctx, t) {
      const mp = P(t, 3.5, 3.85) * (1 - P(t, 5.05, 5.3));            // メニューの開き具合
      const ia = mp > 0 ? 1 : 0;
      desktop(ctx, { bar: { iconActive: ia } });
      const img = snap('desk', c => desktop(c), SEL);
      const r = thumbRect(img), bx = r.x + r.w / 2, by = r.y + r.h / 2;
      const hover = Math.min(E.outCubic(P(t, .9, 1.15)), 1 - P(t, 1.7, 2.0));
      thumbnail(ctx, t, img, { at: -10, hover, out: 1.7 });
      thumbnail(ctx, t, img, { at: 5.5 });
      const geo = menu(ctx, 1032, 30, ITEMS, { p: 0, align: 'right' });
      const iy = geo.ys[TARGET], mx = geo.rect.x + 70;
      const [cx, cy] = track(t, [[0, ...HOME], [.4, ...HOME], K([1.0, bx, by], E.inOutCubic), [1.2, bx, by], [2.4, 330, 520], K([3.4, 1010, 17], E.inOutCubic), [3.55, 1010, 17], K([4.5, mx, iy], E.inOutCubic), [5.1, mx, iy], [6.8, mx, iy], K([7.6, ...HOME], E.inOutCubic)]);
      // 2 本指（カーソルの代わり）
      const fs = E.outCubic(P(t, 1.15, 1.35)), fx = lerp(bx, -10, E.inOutCubic(P(t, 1.5, 2.0))), fa = fs * (1 - P(t, 1.85, 2.1));
      finger(ctx, fx, by - 12, fa, lerp(.6, 1, fs)); finger(ctx, fx + 4, by + 12, fa, lerp(.6, 1, fs));
      if (mp > 0) {
        let hi = -1;
        if (cx > geo.rect.x && cx < geo.rect.x + geo.rect.w && cy > geo.rect.y) { let bd = 1e9; geo.ys.forEach((y, i) => { if (y != null && Math.abs(y - cy) < bd) { bd = Math.abs(y - cy); hi = i; } }); }
        menu(ctx, 1032, 30, ITEMS, { p: mp, hover: mp >= 1 || t > 4 ? hi : -1, align: 'right' });
      }
      ripple(ctx, t, 1010, 17, 3.5); ripple(ctx, t, mx, iy, 5.0);
      const ca = t < 1.2 ? 1 - P(t, 1.1, 1.2) : t < 2.4 ? 0 : P(t, 2.4, 2.55);
      cursor(ctx, cx, cy, { alpha: ca, press: (t >= 3.5 && t < 3.65) || (t >= 5.0 && t < 5.15) ? 1 : 0 });
    },
  });
})();
