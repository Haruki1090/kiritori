/* 注釈エディタ：あとで外せる。⌘W で閉じる → サムネイルにも同じモザイク → ⌘E で開き直す → モザイクを選んで ⌫ → 下の原本の文字が見える → ⌘Z で戻す */
const ED = { x: 100, y: 40, w: 1000, h: 640 };
const HOME = [1120, 690];
const KEY_Y = 712;
const IMW = 640, IMH = 400;
const RM = { x: 26, y: 118, w: 300, h: 56 };   // モザイクの範囲（絵の座標）
const BLK = 14;
let LAY = null;
function card(c) {
  c.fillStyle = C.win; c.fillRect(0, 0, IMW, IMH);
  fillRR(c, 28, 24, 48, 48, 24, C.violet); fillRR(c, 90, 34, 150, 10, 5, C.bar3); fillRR(c, 90, 54, 96, 8, 4, C.bar2);
  fillRR(c, 36, 106, 64, 7, 3.5, C.bar3);
  text(c, 'hello@example.com', 36, 146, { size: 29, weight: 700 });
  fillRR(c, 36, 196, 64, 7, 3.5, C.bar3);
  text(c, 'No. 1234 5678 9012', 36, 236, { size: 29, weight: 700 });
  landscape(c, 396, 96, 208, 160, 4);
  lines(c, 36, 290, 568, 4, { seed: 7, gap: 22 });
}
function lay() {
  if (LAY) return LAY;
  const R = { x: 0, y: 0, w: IMW, h: IMH };
  const base = snap('reopen-base', card, R);                      // 撮ったままの原本
  const done = snap('reopen-done', c => { c.drawImage(base, 0, 0, IMW, IMH); mosaic(c, base, R, RM, { block: BLK }); }, R);   // モザイクを焼いた絵
  const f = editorFrame(mk(4, 4).getContext('2d'), { ...ED, img: base });
  const s = f.area.w / IMW;
  LAY = { base, done, area: f.area, s, X: x => f.area.x + x * s, Y: y => f.area.y + y * s };
  return LAY;
}

const KEYS = [
  { at: .4, until: 1.0, keys: ['⌘', 'W'] }, { at: 2.2, until: 2.8, keys: ['⌘', 'E'] },
  { at: 4.0, until: 4.6, keys: ['⌫'] }, { at: 5.5, until: 6.1, keys: ['⌘', 'Z'] },
];

CLIP({
  dur: 7.4,
  world(ctx, t) {
    const { base, done, area, s, X, Y } = lay();
    desktop(ctx, { wins: [], showDock: false, bar: { appTitle: 'Kiritori' } });

    // エディタの窓（.55–.9 で縮んで閉じ、2.3–2.65 で開き直す）
    const ce = E.inCubic(P(t, .55, .9)), re = E.outCubic(P(t, 2.3, 2.65));
    const a = t < 1.5 ? 1 - ce : re, sc = .88 + .12 * a;
    const moving = a < 1;
    // 動いている間はモザイクを焼いた絵、止まっている間は原本の上にモザイクの絵を重ねる（⌫・⌘Z で出し入れできる）
    const pm = t < 4.0 ? 1 : t < 5.6 ? 1 - P(t, 4.1, 4.25) : P(t, 5.6, 5.75);
    editorFrame(ctx, { ...ED, tool: 'select', img: moving ? done : base, alpha: a, scale: sc });
    if (!moving && pm > 0) withAlpha(ctx, pm, () => ctx.drawImage(done, area.x, area.y, area.w, area.h));
    // 選んだモザイクの枠（3.5 に選び、⌫ で消える）
    const sel = E.outCubic(P(t, 3.5, 3.7)) * (1 - P(t, 4.1, 4.2));
    if (sel > 0) selBox(ctx, { x: X(RM.x), y: Y(RM.y), w: RM.w * s, h: RM.h * s }, sel);

    // サムネイル（閉じたあと左下に出て、⌘E で開くと消える）
    const hover = E.outCubic(P(t, 1.9, 2.1));
    const th = thumbnail(ctx, t, done, { at: 1.05, hover, out: 2.3 });

    // カーソル
    const TC = [22 + 115, 584 + 72], MC = [X(RM.x + RM.w / 2), Y(RM.y + RM.h / 2)], RB = [X(330), Y(335)];
    const cur = track(t, [
      [0, ...HOME], [.9, ...HOME], K([1.7, ...TC], E.inOutCubic), [2.3, ...TC],
      K([3.3, ...MC], E.inOutCubic), [4.2, ...MC], K([4.7, ...RB], E.inOutCubic), [5.9, ...RB], K([6.8, ...HOME], E.inOutCubic), [7.4, ...HOME],
    ]);
    ripple(ctx, t, MC[0], MC[1], 3.5);
    cursor(ctx, cur[0], cur[1], { kind: 'arrow', press: t >= 3.5 && t < 3.64 ? 1 : 0 });
  },
  overlay(ctx, t) { keycaps(ctx, t, KEYS, { y: KEY_Y }); },
});
