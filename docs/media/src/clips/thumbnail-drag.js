/* サムネイルをドラッグして他のアプリ（チャット）へ渡す */
(() => {
  const HOME = [760, 520];
  const shotDraw = c => {
    wallpaper(c);
    appWindow(c, { x: 30, y: 30, w: 340, h: 210, content: (cc, x, y, w, h) => { landscape(cc, x + 16, y + 14, w - 32, 110, 3); lines(cc, x + 16, y + 140, w - 32, 3); } });
  };
  const SHOT = { x: 0, y: 0, w: 400, h: 270 };
  const CHAT = { x: 620, y: 90, w: 540, h: 440 };
  const INPUT = { x: 790, y: 480, w: 350, h: 34 };
  const world = (ctx, t, msgs) => desktop(ctx, { wins: [{ ...WIN.doc, x: 40, y: 70, w: 540, h: 420 }, { ...CHAT, title: '', content: (c, x, y, w, h) => chatContent(c, x, y, w, h, msgs) }] });
  CLIP({
    dur: 6.2,
    world(ctx, t) {
      const img = snap('shot', shotDraw, SHOT);
      const MW = 230, MH = MW * 270 / 400, MX = 828, MY = 239;   // メッセージの画像の位置
      const mp = E.outCubic(P(t, 2.5, 2.9)) * (1 - E.outCubic(P(t, 4.5, 4.9)));
      const msgs = [(c, mx, yy) => withAlpha(c, mp, () => {
        const s = lerp(.94, 1, mp); c.save(); c.translate(MX + MW / 2, MY + MH / 2); c.scale(s, s); c.translate(-MX - MW / 2, -MY - MH / 2);
        fillRR(c, mx, yy, 26, 26, 13, C.teal);
        c.save(); rr(c, MX, MY, MW, MH, 8); c.clip(); c.drawImage(img, MX, MY, MW, MH); c.restore();
        c.strokeStyle = C.winLine; rr(c, MX + .5, MY + .5, MW - 1, MH - 1, 8); c.stroke();
        c.restore();
      })];
      world(ctx, t, msgs);
      // 入力欄の強調（ドラッグが近づいたとき）
      const hl = Math.min(E.outCubic(P(t, 2.0, 2.2)), 1 - P(t, 2.45, 2.7));
      if (hl > 0) withAlpha(ctx, hl, () => { ctx.strokeStyle = C.accent; ctx.lineWidth = 2; rr(ctx, INPUT.x, INPUT.y, INPUT.w, INPUT.h, 10); ctx.stroke(); });
      const hover = Math.min(E.outCubic(P(t, 1.0, 1.25)), 1 - P(t, 1.45, 1.65));
      const r = thumbRect(img), bx = r.x + r.w / 2, by = r.y + r.h / 2;
      thumbnail(ctx, t, img, { at: .15, hover, out: 3.6 });
      const [cx, cy] = track(t, [[0, ...HOME], [.5, ...HOME], K([1.1, bx, by], E.inOutCubic), [1.45, bx, by], K([2.35, 960, 498], E.inOutCubic), [3.3, 960, 498], K([3.5, 1000, 470], E.inOutCubic), [5.1, 1000, 470], K([5.9, ...HOME], E.inOutCubic)]);
      // 掴んでいる間、半透明の画像がカーソルに付く
      const ga = Math.min(E.outCubic(P(t, 1.45, 1.6)), 1 - E.outCubic(P(t, 2.45, 2.7))) * .75;
      if (ga > 0) withAlpha(ctx, ga, () => { shadow(ctx, 16, 6, .5); ctx.drawImage(img, cx - 70, cy - 36, 140, 140 * 270 / 400); noShadow(ctx); });
      cursor(ctx, cx, cy, { press: t >= 1.45 && t < 2.4 ? 1 : 0 });
    },
  });
})();
