/* 固定表示：サムネイルのピン → 最前面に浮かぶ → ドラッグで移動 → スクロールで拡大 → ⌥ + スクロールで不透明度 → ⌘W で閉じる */
(() => {
  const HOME = [760, 520];
  const SHOT = { x: 0, y: 0, w: 400, h: 270 };
  const shotDraw = c => {
    wallpaper(c);
    appWindow(c, { x: 30, y: 30, w: 340, h: 210, content: (cc, x, y, w, h) => { landscape(cc, x + 16, y + 14, w - 32, 110, 3); lines(cc, x + 16, y + 140, w - 32, 3); } });
  };
  /* 浮かんだ画像。影は画面の外に描いた形の影だけを使い、半透明でも本体が黒くならないようにする */
  const pinWin = (ctx, img, cx, cy, w, h, a) => withAlpha(ctx, a, () => {
    const x = cx - w / 2, y = cy - h / 2, s = ctx.getTransform().a;
    ctx.save(); ctx.shadowColor = 'rgba(0,0,0,.55)'; ctx.shadowBlur = 36 * s; ctx.shadowOffsetY = 16 * s; ctx.shadowOffsetX = 6000 * s; fillRR(ctx, x - 6000, y, w, h, 6, '#000'); ctx.restore();
    ctx.save(); rr(ctx, x, y, w, h, 6); ctx.clip(); ctx.drawImage(img, x, y, w, h); ctx.restore();
    ctx.strokeStyle = 'rgba(255,255,255,.4)'; ctx.lineWidth = 1; rr(ctx, x + .5, y + .5, w - 1, h - 1, 6); ctx.stroke();
  });
  /* スクロールの印（小さな上下の矢印）。dir: -1 上、1 下、0 は両方うすく */
  const scrollMark = (ctx, x, y, a, dir) => withAlpha(ctx, a, () => {
    fillRR(ctx, x - 11, y - 20, 22, 40, 11, C.hud);
    [[-1, y - 8], [1, y + 8]].forEach(([d, yy]) => { ctx.fillStyle = dir === d ? '#fff' : 'rgba(255,255,255,.35)'; ctx.beginPath(); ctx.moveTo(x, yy + d * -4); ctx.lineTo(x - 5, yy + d * 3); ctx.lineTo(x + 5, yy + d * 3); ctx.closePath(); ctx.fill(); });
  });
  const C0 = [560, 330];
  CLIP({
    dur: 9.0,
    world(ctx, t) {
      desktop(ctx);
      const img = snap('shot', shotDraw, SHOT);
      const r = thumbRect(img), btn = [r.x + r.w - 18, r.y + 18];
      const hover = Math.min(E.outCubic(P(t, .9, 1.15)), 1 - P(t, 1.65, 1.9));
      thumbnail(ctx, t, img, { at: .15, hover, pressed: t >= 1.5 && t < 1.65 ? 'pin' : null, out: 1.65 });
      // 固定表示
      const sc = track(t, [[4.0, .9], K([4.9, 1.25], E.outCubic)])[0];
      const [px, py] = track(t, [[2.9, ...C0], K([3.6, 610, 345], E.inOutCubic)]);
      let W = 400 * sc, H = 270 * sc, cx0 = px, cy0 = py;
      const fly = E.inOutQuart(P(t, 1.65, 2.2));
      if (t < 2.2) { cx0 = lerp(r.x + r.w / 2, C0[0], fly); cy0 = lerp(r.y + r.h / 2, C0[1], fly); W = lerp(r.w, 360, fly); H = lerp(r.h, 243, fly); }
      const cl = P(t, 7.7, 7.95), op = track(t, [[5.5, 1], K([6.3, .45], E.outCubic)])[0];
      if (t >= 1.65 && cl < 1) { const k = 1 - .06 * E.outCubic(cl); pinWin(ctx, img, cx0, cy0, W * k, H * k, op * (1 - E.inCubic(cl))); }
      // カーソルとスクロールの印
      const [cx, cy] = track(t, [[0, ...HOME], [.5, ...HOME], K([1.1, ...btn], E.inOutCubic), [1.7, ...btn], K([2.6, ...C0], E.inOutCubic), [2.9, ...C0], K([3.6, 610, 345], E.inOutCubic), [7.9, 610, 345], K([8.7, ...HOME], E.inOutCubic)]);
      const sm1 = inout(t, 4.0, 4.95, .12, .12), sm2 = inout(t, 5.5, 6.35, .12, .12);
      scrollMark(ctx, cx + 30, cy + 4, Math.max(sm1, sm2), sm1 > 0 ? (Math.floor(t * 8) % 2 ? -1 : 0) : (Math.floor(t * 8) % 2 ? 1 : 0));
      ripple(ctx, t, btn[0], btn[1], 1.5);
      cursor(ctx, cx, cy, { press: (t >= 1.5 && t < 1.65) || (t >= 2.9 && t < 3.6) ? 1 : 0 });
    },
    overlay(ctx, t) { keycaps(ctx, t, [{ at: 5.3, until: 6.6, keys: ['⌥'] }, { at: 7.2, until: 8.0, keys: ['⌘', 'W'] }]); },
  });
})();
