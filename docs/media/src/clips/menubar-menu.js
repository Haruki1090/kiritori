/* メニューバーのメニュー：アイコンをクリック → 項目の上を強調の帯が滑り降りる → 外をクリックして閉じる */
const HOME = [690, 440];
const MX = MB_ICON.x + 18, MY = 28;
const ITEMS = kiritoriMenu();
const VIS = [0, 1, 2, 3, 5, 6, 7, 9, 10, 12];   // 帯が止まる項目（区切りの上は飛び越える）

CLIP({
  dur: 7.4,
  camera: () => [1.6, 825, 235],
  world(ctx, t) {
    const closeA = 1 - E.inCubic(P(t, 6.3, 6.6));
    desktop(ctx, { bar: { iconActive: E.outCubic(P(t, 1.4, 1.5)) * closeA } });
    const geo = menu(ctx, MX, MY, ITEMS, { p: 0, align: 'right' });
    // 帯とカーソルの y は、止まる項目（VIS）の中心を順に結ぶ
    const u = P(t, 1.9, 5.3) > 0 ? track(t, [[1.9, 0], [5.3, VIS.length - 1]])[0] : 0;
    const k = Math.min(VIS.length - 2, Math.floor(u)), f = u - k;
    let hover = -1, iy = geo.ys[0];
    if (t >= 1.9 && t < 5.7) {
      const a = VIS[k], b = VIS[k + 1];
      hover = f >= 1 ? b : a + f;   // kit の menu が区切りの次の項目へ滑らせる。滑り終わりは b に止める
      iy = lerp(geo.ys[a], geo.ys[b], f);
    }
    if (t >= 5.3) iy = geo.ys[12];
    withAlpha(ctx, closeA, () => menu(ctx, MX, MY, ITEMS, { hover: t < 5.7 ? hover : -1, p: P(t, 1.4, 1.8), align: 'right' }));
    const IX = 880;
    const [cx, cy] = t < 1.9 ? track(t, [[0, ...HOME], [.6, ...HOME], K([1.3, MB_ICON.x, MB_ICON.y], E.inOutCubic), [1.9, MB_ICON.x, MB_ICON.y]])
      : t < 5.7 ? [lerp(MB_ICON.x, IX, E.outCubic(P(t, 1.9, 2.3))), lerp(MB_ICON.y, iy, E.outCubic(P(t, 1.9, 2.3)))]
        : track(t, [[5.7, IX, geo.ys[12]], K([6.25, ...HOME], E.inOutCubic), [7.4, ...HOME]]);
    ripple(ctx, t, MB_ICON.x, MB_ICON.y, 1.4);
    ripple(ctx, t, HOME[0], HOME[1], 6.3);
    cursor(ctx, cx, cy, { press: (t > 1.4 && t < 1.55) || (t > 6.3 && t < 6.45) ? 1 : 0 });
  },
});
