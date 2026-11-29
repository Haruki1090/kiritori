/* 注釈エディタ：渡す・完了。バーの右端の取っ手をチャット窓へドラッグ → ⌘Return で完了（窓が縮んで閉じ、知らせが出る） */
const ED = { x: 20, y: 60, w: 760, h: 520 };
const CHAT = { x: 810, y: 130, w: 370, h: 420 };
const HOME = [1120, 690];
const KEY_Y = 712;
const IMW = 640, IMH = 400;
let LAY = null;
function lay() {
  if (LAY) return LAY;
  const img = snap('ed-chart', c => { c.fillStyle = C.win; c.fillRect(0, 0, IMW, IMH); chartContent(c, 0, 0, IMW, IMH); }, { x: 0, y: 0, w: IMW, h: IMH });
  const f = editorFrame(mk(4, 4).getContext('2d'), { ...ED, img });
  LAY = { img };
  return LAY;
}

const HANDLE = [ED.x + ED.w - 22, ED.y + 37 + 26];
const DROP = [1000, 300];
const GW = 152, GH = 95, GOFF = [-34, 8];      // ドラッグ中の絵（カーソルとの位置関係）
const SLOT = [CHAT.x + 170 + 38, CHAT.y + 37 + 112];   // チャットの中で絵が置かれる所
const REST = [930, 470];
const KEYS = [{ at: 3.0, until: 3.65, keys: ['⌘', 'Return'] }];

CLIP({
  dur: 6.6,
  world(ctx, t) {
    const { img } = lay();
    desktop(ctx, { wins: [], showDock: false, bar: { appTitle: 'Kiritori' } });

    // チャット窓（.3 に開き、5.0 に閉じる）
    const ca = E.outCubic(P(t, .3, .65)) * (1 - E.inCubic(P(t, 5.0, 5.35)));
    const landed = t >= 2.4;
    const over = E.outCubic(P(t, 1.7, 1.9)) * (1 - P(t, 2.15, 2.3));
    const msg = (c, mx, yy) => {
      if (!landed) return;
      fillRR(c, mx, yy, 26, 26, 13, C.accent);
      c.save(); rr(c, mx + 38, yy, GW, GH, 8); c.clip(); c.drawImage(img, mx + 38, yy, GW, GH); c.restore();
    };
    appWindow(ctx, { ...CHAT, alpha: ca, scale: .94 + .06 * ca, highlight: over * .7, content: (c, x, y, w, h) => chatContent(c, x, y, w, h, [msg]) });

    // エディタの窓（3.2–3.55 で縮んで閉じ、5.3–5.65 で開き直す）
    const ce = E.inCubic(P(t, 3.2, 3.55)), re = E.outCubic(P(t, 5.3, 5.65));
    const ea = t < 4.5 ? 1 - ce : re, es = t < 4.5 ? 1 - .14 * ce : .92 + .08 * re;
    editorFrame(ctx, { ...ED, tool: 'select', img, alpha: ea, scale: es });

    // カーソルと、ドラッグ中の絵
    const cur = track(t, [
      [0, ...HOME], [.55, ...HOME], K([1.15, ...HANDLE], E.inOutCubic), [1.25, ...HANDLE],
      K([2.15, ...DROP], E.inOutCubic), [2.25, ...DROP], K([2.8, ...REST], E.inOutCubic), [5.0, ...REST], K([5.9, ...HOME], E.inOutCubic), [6.6, ...HOME],
    ]);
    ripple(ctx, t, HANDLE[0], HANDLE[1], 1.2);
    if (t >= 1.25 && t < 2.4) {
      const gp = E.outCubic(P(t, 1.25, 1.45)), fly = E.outCubic(P(t, 2.15, 2.4));
      const gx = lerp(cur[0] + GOFF[0], SLOT[0], fly), gy = lerp(cur[1] + GOFF[1], SLOT[1], fly), k = lerp(.5, 1, gp);
      ctx.save(); ctx.translate(gx + GW / 2, gy + GH / 2); ctx.scale(k, k);
      shadow(ctx, 22, 8, .5); fillRR(ctx, -GW / 2, -GH / 2, GW, GH, 8, '#000'); noShadow(ctx);
      rr(ctx, -GW / 2, -GH / 2, GW, GH, 8); ctx.clip(); ctx.globalAlpha = .94; ctx.drawImage(img, -GW / 2, -GH / 2, GW, GH);
      ctx.restore();
    }
    cursor(ctx, cur[0], cur[1], { kind: 'arrow', press: t > 1.25 && t < 2.2 ? 1 : 0 });

    toast(ctx, t, { at: 3.7, until: 5.0, label: 'コピーしました' });
  },
  overlay(ctx, t) { keycaps(ctx, t, KEYS, { y: KEY_Y }); },
});
