/* 範囲選択中の修飾キー：⇧ で正方形 → ⌥ で中心から → Space で移動 → Esc でやめる */
const A0 = [330, 200];          // ドラッグの始点
const C1 = [520, 300];          // ドラッグの終点（カーソルはここから動かさない）
const HOME = [760, 520];
const MOVE = [130, 60];         // Space で動かす量

function modRect(t) {
  const sh = E.outCubic(P(t, 2.3, 2.55)) * (1 - E.outCubic(P(t, 3.5, 3.75)));
  const al = E.outCubic(P(t, 3.9, 4.15)) * (1 - E.outCubic(P(t, 5.0, 5.25)));
  const o = E.inOutCubic(P(t, 5.5, 6.1));
  const [cx, cy] = track(t, [[1.2, ...A0], K([2.0, ...C1], E.outCubic)]);
  let dx = cx - A0[0], dy = cy - A0[1];
  const s = Math.max(Math.abs(dx), Math.abs(dy));
  dx = lerp(dx, Math.sign(dx) * s, sh); dy = lerp(dy, Math.sign(dy) * s, sh);
  const x1 = A0[0] - al * dx + MOVE[0] * o, y1 = A0[1] - al * dy + MOVE[1] * o;
  return { x: x1, y: y1, w: A0[0] + dx + MOVE[0] * o - x1, h: A0[1] + dy + MOVE[1] * o - y1 };
}

CLIP({
  dur: 7.8,
  camera: () => [1.25, 480, 300],
  world(ctx, t) {
    desktop(ctx);
    const frozen = inout(t, .7, 6.9, .15, .25);
    if (frozen > 0) withAlpha(ctx, frozen, () => selection(ctx, t < 1.2 ? { x: 0, y: 0, w: 0, h: 0 } : modRect(t), { dim: .45 }));
    const [cx, cy] = track(t, [[0, ...HOME], K([1.1, ...A0], E.outCubic), [1.2, ...A0], K([2.0, ...C1], E.outCubic), [5.5, ...C1], [6.1, C1[0] + MOVE[0], C1[1] + MOVE[1]], [6.9, C1[0] + MOVE[0], C1[1] + MOVE[1]], [7.5, ...HOME]]);
    const cross = t > .8 && t < 6.9;
    cursor(ctx, cx, cy, { kind: cross ? 'cross' : 'arrow', press: t > 1.2 && t < 6.5 ? 1 : 0 });
  },
  overlay(ctx, t) {
    keycaps(ctx, t, [
      { at: .3, until: 1.0, keys: ['⌥', '⇧', '4'] },
      { at: 2.2, until: 3.5, keys: ['⇧'] },
      { at: 3.85, until: 5.0, keys: ['⌥'] },
      { at: 5.35, until: 6.3, keys: ['Space'] },
      { at: 6.45, until: 7.1, keys: ['Esc'] },
    ]);
  },
});
