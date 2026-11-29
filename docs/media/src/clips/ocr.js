/* 文字を読み取る（OCR）：⌥⇧2 → 段落をドラッグ → 光の帯が上から下へ走査 → 「文字をコピーしました」→ メモ窓に ⌘V で同じ文字が貼られる */
const HOME = [470, 560];
const A0 = [84, 140], B0 = [600, 292];
const SEL = { x: A0[0], y: A0[1], w: B0[0] - A0[0], h: B0[1] - A0[1] };
const TXT = ['春の終わりに、小さな図書館で新しい本を借りた。', '窓の外では雨が静かに降り、街の音が遠くなる。', '帰り道には、温かいお茶を買って歩いた。', 'A quiet afternoon, a good book, and a cup of tea.'];
const NOTE = { x: 700, y: 300, w: 440, h: 260 };
const NOTE_CLICK = [900, 440];

function textContent(c, x, y, w, h) {
  lines(c, x + 36, y + 24, 150, 1, { col: C.bar, h: 6 });
  [62, 96, 130, 174].forEach((dy, i) => text(c, TXT[i], x + 36, y + dy, { size: 17, weight: 500, color: C.text }));
  lines(c, x + 36, y + 224, w - 72, 4, { seed: 21 });
}
const noteWin = (n, caret, a) => ({ ...NOTE, content: (c, x, y, w, h) => withAlpha(c, a, () => notesContent(c, x, y, w, h, TXT.slice(0, n).join('\n'), caret)) });

CLIP({
  dur: 8.0,
  world(ctx, t) {
    const n = t < 4.85 ? 0 : Math.min(4, Math.floor((t - 4.85) / .1) + 1);
    const a = 1 - E.inCubic(P(t, 7.2, 7.5));
    desktop(ctx, { showDock: true, wins: [{ ...WIN.doc, content: textContent, active: t < 4.4 || t >= 7.3 }, { ...noteWin(n, t > 4.4 && t < 7.3, a), active: t >= 4.4 && t < 7.3 }] });
    // 止まった画面と範囲
    const frozen = inout(t, .7, 3.6, .15, .2);
    const dragP = E.outCubic(P(t, 1.3, 2.2));
    const rect = { x: SEL.x, y: SEL.y, w: SEL.w * dragP, h: SEL.h * dragP };
    if (frozen > 0) withAlpha(ctx, frozen, () => {
      selection(ctx, rect, { dim: .45 });
      // 走査の光の帯
      const sp = P(t, 2.45, 3.25);
      if (sp > 0 && sp < 1) {
        const by = lerp(SEL.y, SEL.y + SEL.h, E.inOutCubic(sp));
        ctx.save(); ctx.beginPath(); ctx.rect(SEL.x, SEL.y, SEL.w, SEL.h); ctx.clip();
        const g = ctx.createLinearGradient(0, by - 34, 0, by); g.addColorStop(0, 'rgba(91,156,255,0)'); g.addColorStop(1, 'rgba(91,156,255,.5)');
        ctx.fillStyle = g; ctx.fillRect(SEL.x, by - 34, SEL.w, 34);
        ctx.fillStyle = C.accent; ctx.fillRect(SEL.x, by - 1, SEL.w, 2);
        ctx.restore();
      }
    });
    toast(ctx, t, { at: 3.4, until: 4.5, label: '文字をコピーしました' });
    const [cx, cy] = track(t, [[0, ...HOME], [.5, ...HOME], K([1.2, ...A0], E.outCubic), [1.3, ...A0], K([2.2, ...B0], E.outCubic), [3.5, ...B0], K([4.3, ...NOTE_CLICK], E.inOutCubic), [6.6, ...NOTE_CLICK], K([7.4, ...HOME], E.inOutCubic)]);
    const cross = t > .85 && t < 3.3;
    ripple(ctx, t, NOTE_CLICK[0], NOTE_CLICK[1], 4.35);
    cursor(ctx, cx, cy, { kind: cross ? 'cross' : 'arrow', press: (t > 1.3 && t < 2.2) || (t > 4.35 && t < 4.5) ? 1 : 0 });
  },
  overlay(ctx, t) { keycaps(ctx, t, [{ at: .3, until: 1.05, keys: ['⌥', '⇧', '2'] }, { at: 4.65, until: 5.5, keys: ['⌘', 'V'] }]); },
});
