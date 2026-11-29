/* 設定：一般（撮影したあと）→ ショートカットの記録 → サムネイルの出す隅 → 閉じる */
(() => {
  const HOME = [760, 520];
  const W0 = { x: 320, y: 70, w: 560 }, CY = W0.y + 37, BY = CY + 77;          // 窓、中身の原点、タブの下
  const TABS = [{ l: '一般', g: 'gear' }, { l: '撮影', g: 'dashed' }, { l: 'ショートカット', g: 'cmd' }, { l: 'サムネイル', g: 'window' }, { l: '保存', g: 'save' }];
  const BODY = [195, 310, 205], HH = BODY.map(b => 37 + 77 + b);
  const tabX = i => W0.x + 88 + i * 96, tabY = CY + 38;
  const AFTER = ['クリップボードにコピーする', 'サムネイルを表示する', 'フォルダに自動で保存する'];
  const KEYS = [['範囲を撮影', '⌥⇧4'], ['ウィンドウを撮影', '⌥⇧5'], ['全画面を撮影', '⌥⇧3'], ['前回と同じ範囲を撮影', '⌥⇧6'], ['文字を読み取る（OCR）', '⌥⇧2'], ['履歴を開く', '⌥⇧1']];
  const TOG3 = [W0.x + W0.w - 70 + 19, BY + 56 + 2 * 46];
  const REC0 = [W0.x + W0.w - 112 + 34, BY + 34];
  const CORNER = i => [W0.x + 32 + i * 114, BY + 40];   // 左上・右上・左下・右下の図の左上
  const label = (c, s, x, y) => text(c, s, x, y, { size: 12, weight: 700, color: C.sub });
  const tabBar = (c, t, selX) => {
    c.fillStyle = C.winLine; c.fillRect(W0.x, CY + 76, W0.w, 1);
    fillRR(c, selX - 44, tabY - 29, 88, 58, 10, C.bar);
    TABS.forEach((tb, i) => {
      const x = tabX(i), col = i === Math.round((selX - W0.x - 88) / 96) ? C.text : C.sub;
      if (tb.g === 'cmd') text(c, '⌘', x, tabY - 9, { size: 19, weight: 600, color: col, align: 'center' }); else glyph(c, tb.g, x, tabY - 9, 18, col, 1.6);
      text(c, tb.l, x, tabY + 17, { size: 11.5, weight: 600, color: col, align: 'center' });
    });
  };
  const pageGeneral = (c, on3) => {
    label(c, '撮影したあと', W0.x + 32, BY + 24);
    AFTER.forEach((s, i) => {
      const y = BY + 56 + i * 46;
      if (i) { c.fillStyle = C.winLine; c.fillRect(W0.x + 32, y - 23, W0.w - 64, 1); }
      text(c, s, W0.x + 32, y, { size: 14, weight: 500 });
      toggle(c, W0.x + W0.w - 70, y - 11, i === 2 ? on3 : 1);
    });
  };
  const pageKeys = (c, t) => {
    KEYS.forEach(([s, k], i) => {
      const y = BY + 34 + i * 48;
      if (i) { c.fillStyle = C.winLine; c.fillRect(W0.x + 32, y - 24, W0.w - 64, 1); }
      text(c, s, W0.x + 32, y, { size: 14, weight: 500 });
      const fx = W0.x + W0.w - 244, bx = W0.x + W0.w - 112;
      fillRR(c, fx, y - 15, 96, 30, 8, C.bar);
      if (i === 0) {
        const wait = P(t, 2.75, 2.85) * (1 - P(t, 3.6, 3.65));
        if (wait > 0) { const blink = .55 + .45 * Math.sin((t - 2.75) * TAU * 1.6); withAlpha(c, wait, () => { fillRR(c, fx, y - 15, 96, 30, 8, C.accentSoft); c.strokeStyle = C.accent; c.lineWidth = 2; c.globalAlpha *= blink; rr(c, fx + 1, y - 14, 94, 28, 7); c.stroke(); }); }
        const done = t >= 3.6;
        if (!done && !wait) text(c, k, fx + 48, y + .5, { size: 14, weight: 600, align: 'center', fam: MONO });
        else if (done) {
          const sp = spring(t - 3.6, 1.4, 9);
          withAlpha(c, 1 - P(t, 3.65, 4.2), () => { c.strokeStyle = C.accent; c.lineWidth = 2; rr(c, fx + 1, y - 14, 94, 28, 7); c.stroke(); });
          c.save(); c.translate(fx + 48, y); c.scale(lerp(.8, 1, sp), lerp(.8, 1, sp)); text(c, '⌥⇧7', 0, .5, { size: 14, weight: 600, align: 'center', fam: MONO }); c.restore();
        }
      } else text(c, k, fx + 48, y + .5, { size: 14, weight: 600, align: 'center', fam: MONO });
      const pr = i === 0 && t >= 2.7 && t < 2.85 ? .9 : 1;
      fillRR(c, bx + 68 * (1 - pr) / 2, y - 15 + 30 * (1 - pr) / 2, 68 * pr, 30 * pr, 8, C.bar2); text(c, '記録', bx + 34, y + .5, { size: 13, weight: 600, align: 'center' });
    });
  };
  const pageThumb = (c, e) => {
    label(c, '出す隅', W0.x + 32, BY + 24);
    for (let i = 0; i < 4; i++) {
      const [x, y] = CORNER(i), w = i === 2 ? 1 - e : i === 0 ? e : 0;
      fillRR(c, x, y, 100, 64, 8, C.bar);
      const mx = i % 2 ? x + 100 - 8 - 30 : x + 8, my = i < 2 ? y + 8 : y + 64 - 8 - 20;
      fillRR(c, mx, my, 30, 20, 5, C.bar3); if (w > 0) withAlpha(c, w, () => fillRR(c, mx, my, 30, 20, 5, C.accent));
      if (w > 0) withAlpha(c, w, () => { c.strokeStyle = C.accent; c.lineWidth = 2; rr(c, x - 1, y - 1, 102, 66, 9); c.stroke(); });
    }
    label(c, '自動で閉じるまでの秒数', W0.x + 32, BY + 134);
    fillRR(c, W0.x + 32, BY + 161, 380, 6, 3, C.bar2); fillRR(c, W0.x + 32, BY + 161, 130, 6, 3, C.accent);
    c.fillStyle = '#fff'; shadow(c, 4, 1, .35); c.beginPath(); c.arc(W0.x + 162, BY + 164, 9, 0, TAU); c.fill(); noShadow(c);
    text(c, '5 秒', W0.x + W0.w - 32, BY + 164, { size: 14, weight: 600, align: 'right' });
  };
  CLIP({
    dur: 7.8,
    camera: () => [1.3, 600, 300],
    world(ctx, t) {
      desktop(ctx, { showDock: false });
      const H = track(t, [[0, HH[0]], [1.8, HH[0]], K([2.2, HH[1]], E.outCubic), [4.6, HH[1]], K([5.0, HH[2]], E.outCubic)])[0];
      const wa = E.outCubic(P(t, .2, .45)) * (1 - E.outCubic(P(t, 6.55, 6.8)));
      const selX = track(t, [[0, tabX(0)], [1.8, tabX(0)], K([2.2, tabX(2)], E.outCubic), [4.6, tabX(2)], K([5.0, tabX(3)], E.outCubic)])[0];
      const on3 = E.outCubic(P(t, 1.0, 1.2)), eC = E.outCubic(P(t, 5.6, 5.85));
      if (wa > 0) appWindow(ctx, { ...W0, h: H, title: '', alpha: wa, scale: .97 + .03 * wa, content: c => {
        tabBar(c, t, selX);
        const o1 = E.outCubic(P(t, 1.8, 1.95)), i1 = E.outCubic(P(t, 1.95, 2.2)), o2 = E.outCubic(P(t, 4.6, 4.75)), i2 = E.outCubic(P(t, 4.75, 5.0));
        withAlpha(c, 1 - o1, () => pageGeneral(c, on3));
        withAlpha(c, i1 * (1 - o2), () => pageKeys(c, t));
        withAlpha(c, i2, () => pageThumb(c, eC));
      } });
      const TAB2 = [tabX(2), tabY], TAB3 = [tabX(3), tabY], TL = [CORNER(0)[0] + 50, CORNER(0)[1] + 32], RED = [W0.x + 20, W0.y + 18];
      const [cx, cy] = track(t, [[0, ...HOME], [.3, ...HOME], K([.95, ...TOG3], E.inOutCubic), [1.2, ...TOG3], K([1.75, ...TAB2], E.inOutCubic), [2.2, ...TAB2], K([2.65, ...REC0], E.inOutCubic), [3.0, ...REC0], K([4.55, ...TAB3], E.inOutCubic), [5.0, ...TAB3], K([5.55, ...TL], E.inOutCubic), [5.9, ...TL], K([6.45, ...RED], E.inOutCubic), [6.7, ...RED], K([7.6, ...HOME], E.inOutCubic)]);
      [[TOG3, 1.0], [TAB2, 1.8], [REC0, 2.7], [TAB3, 4.6], [TL, 5.6], [RED, 6.5]].forEach(([p, a]) => ripple(ctx, t, p[0], p[1], a));
      cursor(ctx, cx, cy, { press: [1.0, 1.8, 2.7, 4.6, 5.6, 6.5].some(a => t >= a && t < a + .15) ? 1 : 0 });
    },
    overlay(ctx, t) { keycaps(ctx, t, [{ at: 3.15, until: 4.0, keys: ['⌥', '⇧', '7'] }], { y: LH - 50 }); },
  });
})();
