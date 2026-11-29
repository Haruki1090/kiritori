/* 固定表示のロック：右クリック → ロック → クリックが下の窓へ通る → メニューバーから解除 */
(() => {
  const HOME = [760, 520];
  const SHOT = { x: 0, y: 0, w: 400, h: 270 };
  const shotDraw = c => landscape(c, 0, 0, 400, 270, 5);
  const PIN = { cx: 560, cy: 330, w: 380, h: 256, a: .5 };
  const CTL = { x: 340, y: 200, w: 420, h: 260 };
  const TOG = { x: CTL.x + CTL.w - 80 + 27, y: CTL.y + 37 + 40 + 54 };   // 下の窓のトグルの中心
  const MENU_PIN = [{ label: 'コピー', key: '⌘C' }, '保存', '注釈', '不透明度', '実寸に戻す', { sep: true }, 'ロック', { label: '閉じる', key: '⌘W' }];
  const MENU_BAR = kiritoriMenu(true), UNLOCK = menuIndex(MENU_BAR, '固定表示のロックを解除');
  const ctlContent = on => (c, x, y, w, h) => {
    for (let i = 0; i < 3; i++) {
      const ry = y + 40 + i * 54;
      fillRR(c, x + 12, ry - 24, w - 24, 48, 10, C.winTop); if (i === 1) withAlpha(c, on, () => fillRR(c, x + 12, ry - 24, w - 24, 48, 10, 'rgba(91,156,255,.3)'));
      fillRR(c, x + 28, ry - 14, 28, 28, 8, [C.accent, C.violet, C.teal][i]);
      lines(c, x + 72, ry - 8, 150, 2, { gap: 14, h: 6, col: C.bar2, seed: 20 + i });
      toggle(c, x + w - 80, ry - 15, i === 1 ? on : i === 0 ? 1 : 0, { w: 54, h: 30 });
    }
  };
  const nearest = (geo, cx, cy) => {
    let hi = -1; const r = geo.rect;
    if (cx > r.x && cx < r.x + r.w && cy > r.y) { let bd = 1e9; geo.ys.forEach((y, i) => { if (y != null && Math.abs(y - cy) < bd) { bd = Math.abs(y - cy); hi = i; } }); }
    return hi;
  };
  CLIP({
    dur: 7.7,
    world(ctx, t) {
      const mpBar = P(t, 5.0, 5.35) * (1 - P(t, 6.25, 6.5));
      const mpPin = P(t, .95, 1.25) * (1 - P(t, 2.15, 2.4));
      const on = Math.max(0, E.outCubic(P(t, 3.2, 3.4)) - E.outCubic(P(t, 3.9, 4.1)));
      desktop(ctx, { wins: [WIN.doc, { ...CTL, title: '', content: ctlContent(on) }], bar: { iconActive: mpBar > 0 ? 1 : 0 } });
      const img = snap('shot', shotDraw, SHOT);
      // 固定表示（半透明）
      const x = PIN.cx - PIN.w / 2, y = PIN.cy - PIN.h / 2, s = ctx.getTransform().a;
      withAlpha(ctx, PIN.a, () => {
        ctx.save(); ctx.shadowColor = 'rgba(0,0,0,.55)'; ctx.shadowBlur = 36 * s; ctx.shadowOffsetY = 16 * s; ctx.shadowOffsetX = 6000 * s; fillRR(ctx, x - 6000, y, PIN.w, PIN.h, 6, '#000'); ctx.restore();
        ctx.save(); rr(ctx, x, y, PIN.w, PIN.h, 6); ctx.clip(); ctx.drawImage(img, x, y, PIN.w, PIN.h); ctx.restore();
        ctx.strokeStyle = 'rgba(255,255,255,.5)'; ctx.lineWidth = 1; rr(ctx, x + .5, y + .5, PIN.w - 1, PIN.h - 1, 6); ctx.stroke();
      });
      // 鍵の印
      const lk = E.outCubic(P(t, 2.45, 2.75)) * (1 - E.inCubic(P(t, 6.55, 6.7)));
      if (lk > 0) { ctx.save(); ctx.translate(x + PIN.w - 24, y + 24); const sc = lerp(.5, 1, spring(t - 2.45, 1.2, 9)); ctx.scale(t > 6.5 ? 1 : sc, t > 6.5 ? 1 : sc); withAlpha(ctx, lk, () => { fillRR(ctx, -16, -16, 32, 32, 16, C.accent); glyph(ctx, 'lock', 0, .5, 15, '#fff'); }); ctx.restore(); }
      // メニュー
      const gPin = menu(ctx, 524, 264, MENU_PIN, { p: 0 }), gBar = menu(ctx, 1032, 30, MENU_BAR, { p: 0, align: 'right' });
      const [cx, cy] = track(t, [[0, ...HOME], [.3, ...HOME], K([.85, 520, 260], E.inOutCubic), [1.4, 520, 260], K([2.05, gPin.rect.x + 60, gPin.ys[6]], E.inOutCubic), [2.2, gPin.rect.x + 60, gPin.ys[6]],
        [2.5, gPin.rect.x + 60, gPin.ys[6]], K([3.1, TOG.x, TOG.y], E.inOutCubic), [4.2, TOG.x, TOG.y], K([4.9, 1010, 17], E.inOutCubic), [5.1, 1010, 17], K([6.1, gBar.rect.x + 70, gBar.ys[UNLOCK]], E.inOutCubic), [6.8, gBar.rect.x + 70, gBar.ys[UNLOCK]], K([7.5, ...HOME], E.inOutCubic)]);
      if (mpPin > 0) menu(ctx, 524, 264, MENU_PIN, { p: mpPin, hover: t > 1.35 ? nearest(gPin, cx, cy) : -1 });
      if (mpBar > 0) menu(ctx, 1032, 30, MENU_BAR, { p: mpBar, hover: t > 5.4 ? nearest(gBar, cx, cy) : -1, align: 'right' });
      ripple(ctx, t, 520, 260, .9); ripple(ctx, t, gPin.rect.x + 60, gPin.ys[6], 2.1); ripple(ctx, t, TOG.x, TOG.y, 3.2); ripple(ctx, t, TOG.x, TOG.y, 3.9); ripple(ctx, t, 1010, 17, 5.0); ripple(ctx, t, gBar.rect.x + 70, gBar.ys[UNLOCK], 6.2);
      const pr = [[.9, 1.0], [2.1, 2.2], [3.2, 3.3], [3.9, 4.0], [5.0, 5.1], [6.2, 6.3]].some(([a, b]) => t >= a && t < b);
      cursor(ctx, cx, cy, { press: pr ? 1 : 0 });
    },
  });
})();
