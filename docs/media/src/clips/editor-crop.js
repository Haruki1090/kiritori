/* 注釈エディタ：切り抜き。C → 角をドラッグして範囲を狭める → Return で確定（寄って収まる）→ ⌘Z で元の大きさに戻す */
const ED = { x: 100, y: 40, w: 1000, h: 640 };
const HOME = [1120, 690];
const KEY_Y = 712;
const IMW = 640, IMH = 400;
const CR = { x: 300, y: 60, w: 320, h: 270 };   // 切り抜く範囲（絵の座標）
let LAY = null;
function scene(c) { c.fillStyle = C.win; c.fillRect(0, 0, IMW, IMH); landscape(c, 0, 0, IMW, IMH, 4); }
function lay() {
  if (LAY) return LAY;
  const img = snap('crop-full', scene, { x: 0, y: 0, w: IMW, h: IMH });
  const cimg = snap('crop-part', scene, CR);
  const a1 = editorFrame(mk(4, 4).getContext('2d'), { ...ED, img }).area;
  const a2 = editorFrame(mk(4, 4).getContext('2d'), { ...ED, img: cimg }).area;
  LAY = { img, a1, a2, s: a1.w / IMW };
  return LAY;
}

const KEYS = [{ at: .25, until: .85, keys: ['C'] }, { at: 3.5, until: 4.1, keys: ['Return'] }, { at: 5.3, until: 5.9, keys: ['⌘', 'Z'] }];
const toolAt = t => t >= .3 && t < 3.7 ? 'crop' : 'select';

/* 切り抜きの UI：外側を暗く、枠・三分割の線・四隅のハンドル */
function cropUI(ctx, area, r, a) {
  if (a <= 0) return;
  withAlpha(ctx, a, () => {
    spotlight(ctx, area, r, { a: .58 });
    ctx.save(); ctx.lineCap = 'butt';
    ctx.strokeStyle = 'rgba(255,255,255,.4)'; ctx.lineWidth = 1;
    ctx.beginPath();
    for (let i = 1; i <= 2; i++) { ctx.moveTo(r.x + r.w * i / 3, r.y); ctx.lineTo(r.x + r.w * i / 3, r.y + r.h); ctx.moveTo(r.x, r.y + r.h * i / 3); ctx.lineTo(r.x + r.w, r.y + r.h * i / 3); }
    ctx.stroke();
    ctx.strokeStyle = '#fff'; ctx.lineWidth = 1.5; ctx.strokeRect(r.x, r.y, r.w, r.h);
    ctx.lineWidth = 4; ctx.lineCap = 'square'; ctx.beginPath(); const L = 18;
    [[0, 0, 1, 1], [1, 0, -1, 1], [0, 1, 1, -1], [1, 1, -1, -1]].forEach(([hx, hy, dx, dy]) => {
      const x = r.x + r.w * hx, y = r.y + r.h * hy;
      ctx.moveTo(x + dx * L, y); ctx.lineTo(x, y); ctx.lineTo(x, y + dy * L);
    });
    ctx.stroke(); ctx.restore();
  });
}

CLIP({
  dur: 6.6,
  world(ctx, t) {
    const { img, a1, a2, s } = lay();
    desktop(ctx, { wins: [], showDock: false, bar: { appTitle: 'Kiritori' } });
    editorFrame(ctx, { ...ED, tool: toolAt(t) });   // 画像は自分で描く（寄る動きのため）
    // 画像：確定すると、切り抜いた範囲が置き場所いっぱいに収まる
    const zi = E.inOutQuart(P(t, 3.75, 4.2)), zo = E.inOutQuart(P(t, 5.4, 5.85)), e = zi * (1 - zo);
    const D = { x: lerp(a1.x, a2.x, e), y: lerp(a1.y, a2.y, e), w: lerp(a1.w, a2.w, e), h: lerp(a1.h, a2.h, e) };
    const S = { x: lerp(0, CR.x, e), y: lerp(0, CR.y, e), w: lerp(IMW, CR.w, e), h: lerp(IMH, CR.h, e) }, k = img.width / IMW;
    shadow(ctx, 20, 6, .5); ctx.fillStyle = '#000'; ctx.fillRect(D.x, D.y, D.w, D.h); noShadow(ctx);
    ctx.drawImage(img, S.x * k, S.y * k, S.w * k, S.h * k, D.x, D.y, D.w, D.h);

    // 範囲（左上 → 右下の順に角を引く）
    const e1 = E.outCubic(P(t, 1.1, 1.8)), e2 = E.outCubic(P(t, 2.5, 3.2));
    const X = x => a1.x + x * s, Y = y => a1.y + y * s;
    const x0 = lerp(0, CR.x, e1), y0 = lerp(0, CR.y, e1), x1 = lerp(IMW, CR.x + CR.w, e2), y1 = lerp(IMH, CR.y + CR.h, e2);
    const r = { x: X(x0), y: Y(y0), w: (x1 - x0) * s, h: (y1 - y0) * s };
    cropUI(ctx, a1, r, E.outCubic(P(t, .35, .6)) * (1 - P(t, 3.65, 3.8)));

    // カーソル
    const cur = track(t, [
      [0, ...HOME], [.35, ...HOME], K([1.0, X(0), Y(0)], E.inOutCubic), [1.1, X(0), Y(0)], K([1.8, X(CR.x), Y(CR.y)], E.outCubic),
      K([2.4, X(IMW), Y(IMH)], E.inOutCubic), [2.5, X(IMW), Y(IMH)], K([3.2, X(CR.x + CR.w), Y(CR.y + CR.h)], E.outCubic),
      K([3.9, ...HOME], E.inOutCubic), [6.6, ...HOME],
    ]);
    cursor(ctx, cur[0], cur[1], { kind: 'arrow', press: (t > 1.1 && t < 1.8) || (t > 2.5 && t < 3.2) ? 1 : 0 });
  },
  overlay(ctx, t) { keycaps(ctx, t, KEYS, { y: KEY_Y }); },
});
