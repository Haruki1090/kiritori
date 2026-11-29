/* Kiritori 使い方クリップの共通キット。
   - 描画は決定的（同じコマ番号 → 同じ画素）。Math.random() と Date は使わない。
   - 座標は論理サイズ LW×LH（1200×750）で書く。キャンバスは ?w= の幅（既定 1920）に拡大して描く。
   - クリップは clips/<name>.js で CLIP({ dur, world(ctx,t), overlay(ctx,t), camera(t) }) を呼ぶ。
     world はカメラの中（画面そのもの）、overlay はカメラの外（キーの表示など）。
   - 最後の loop 秒（既定 0）で先頭のコマへ溶かす。できるだけ、最後のコマを先頭と同じ状態にして 0 のままにする。
   - GIF の容量の約束：GIF はコマごとに「変わった所を囲む 1 つの矩形」だけを書く。
     画面全体が動く（カメラの寄り引き・全面のフェード・画面の端から端までの線）と、そのコマは丸ごと書き直しになる。
     カメラは 0.3〜0.45 秒で素早く動かして止める。寄ったまま操作し、引くのも 1 回にする。 */
'use strict';
const Q = new URLSearchParams(location.search);
const LW = 1200, LH = 750;
const CW = +Q.get('w') || 1920, CH = Math.round(CW * LH / LW), SC = CW / LW;
const FPS = +Q.get('fps') || 25;
const canvas = document.getElementById('c'); canvas.width = CW; canvas.height = CH;
const octx = canvas.getContext('2d');
const mk = (w = CW, h = CH) => { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; };

/* ---------------- 数学・時間 ---------------- */
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const lerp = (a, b, t) => a + (b - a) * t;
const P = (t, a, b) => clamp((t - a) / (b - a));
const TAU = Math.PI * 2;
const q = t => Math.round(t * FPS) / FPS;
const E = {
  linear: t => t,
  outCubic: t => 1 - Math.pow(1 - t, 3), inCubic: t => t * t * t,
  inOutCubic: t => t < .5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2,
  outQuart: t => 1 - Math.pow(1 - t, 4), inQuart: t => t * t * t * t,
  inOutQuart: t => t < .5 ? 8 * t * t * t * t : 1 - Math.pow(-2 * t + 2, 4) / 2,
  outExpo: t => t >= 1 ? 1 : 1 - Math.pow(2, -10 * t), inExpo: t => t <= 0 ? 0 : Math.pow(2, 10 * t - 10),
  inOutExpo: t => t <= 0 ? 0 : t >= 1 ? 1 : t < .5 ? Math.pow(2, 20 * t - 10) / 2 : (2 - Math.pow(2, -20 * t + 10)) / 2,
  outBack: t => { const c1 = 1.4, c3 = c1 + 1; return 1 + c3 * Math.pow(t - 1, 3) + c1 * Math.pow(t - 1, 2); },
};
/* 0→1、少し行き過ぎて戻る */
const spring = (t, f = 1.6, d = 8) => t <= 0 ? 0 : 1 - Math.exp(-d * t) * Math.cos(f * TAU * t);
function hash(n) { n = (n ^ 61) ^ (n >>> 16); n = n + (n << 3); n = n ^ (n >>> 4); n = Math.imul(n, 0x27d4eb2d); n = n ^ (n >>> 15); return (n >>> 0) / 4294967296; }
function rng(seed) { let a = seed >>> 0; return () => { a |= 0; a = a + 0x6D2B79F5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; }

/* キーフレーム。keys = [[秒, 値…], …]。区間ごとに ease（既定 inOutCubic）で補間する。
   値の数は任意（[t, x, y] ならカーソルの位置）。戻り値は値の配列。 */
function track(t, keys, ease = E.inOutCubic) {
  if (t <= keys[0][0]) return keys[0].slice(1);
  for (let i = 1; i < keys.length; i++) {
    if (t <= keys[i][0]) {
      const a = keys[i - 1], b = keys[i], e = (b.ease || ease)(P(t, a[0], b[0]));
      return a.slice(1).map((v, k) => typeof v === 'number' ? lerp(v, b[k + 1], e) : (e < .5 ? v : b[k + 1]));
    }
  }
  return keys[keys.length - 1].slice(1);
}
const K = (arr, ease) => { arr.ease = ease; return arr; };   // 区間ごとの ease を付ける: K([1.2, x, y], E.outExpo)
/* in→hold→out の出入り 0..1..0 */
const inout = (t, a, b, fi = .25, fo = .25) => Math.min(E.outCubic(P(t, a, a + fi)), 1 - E.inCubic(P(t, b - fo, b)));

/* ---------------- 色・書体 ---------------- */
const C = {
  wall: '#0D1020', wallGlow: '#1C2247', wallGlow2: '#2A1F45',
  menubar: 'rgba(10,12,22,.72)',
  win: '#1A1D27', winTop: '#20232E', winLine: 'rgba(255,255,255,.08)',
  bar: '#2B2F3C', bar2: '#363B4A', bar3: '#444A5C',
  text: '#ECEEF4', sub: '#8E93A4', faint: '#5E6475',
  accent: '#5B9CFF', accentSoft: 'rgba(91,156,255,.22)', red: '#FF5A4E', yellow: '#FFC94D', green: '#3ED38E', violet: '#9C7BFF', pink: '#FF7AB6', teal: '#3CCFD0',
  hud: 'rgba(22,24,33,.92)', hudLine: 'rgba(255,255,255,.12)',
};
const FONT = 'system-ui, -apple-system, "Hiragino Sans", sans-serif';
const MONO = '"SF Mono", Menlo, monospace';
const font = (px, w = 500, fam = FONT) => `${w} ${px}px ${fam}`;

/* ---------------- 描画の小道具 ---------------- */
function rr(ctx, x, y, w, h, r) { r = Math.max(0, Math.min(r, Math.abs(w) / 2, Math.abs(h) / 2)); ctx.beginPath(); ctx.roundRect(x, y, w, h, r); }
function fillRR(ctx, x, y, w, h, r, col) { rr(ctx, x, y, w, h, r); ctx.fillStyle = col; ctx.fill(); }
/* 影（shadowBlur は座標変換の影響を受けないので、拡大率を掛ける） */
function shadow(ctx, blur = 30, oy = 12, a = .45) { const s = ctx.getTransform().a; ctx.shadowColor = `rgba(0,0,0,${a})`; ctx.shadowBlur = blur * s; ctx.shadowOffsetY = oy * s; ctx.shadowOffsetX = 0; }
function noShadow(ctx) { ctx.shadowColor = 'transparent'; ctx.shadowBlur = 0; ctx.shadowOffsetY = 0; }
function text(ctx, s, x, y, { size = 13, weight = 500, color = C.text, align = 'left', base = 'middle', fam = FONT, track = 0 } = {}) {
  ctx.font = font(size, weight, fam); ctx.fillStyle = color; ctx.textAlign = align; ctx.textBaseline = base; ctx.letterSpacing = `${track}px`; ctx.fillText(s, x, y); ctx.letterSpacing = '0px';
}
function textW(ctx, s, size = 13, weight = 500, fam = FONT) { ctx.font = font(size, weight, fam); return ctx.measureText(s).width; }
function withAlpha(ctx, a, fn) { if (a <= 0) return; ctx.save(); ctx.globalAlpha *= a; fn(); ctx.restore(); }

/* ---------------- 絵（窓の中身・撮影対象） ---------------- */
/* 風景のイラスト（モザイク・切り抜きの対象に使う） */
function landscape(ctx, x, y, w, h, seed = 1) {
  ctx.save(); rr(ctx, x, y, w, h, 8); ctx.clip();
  const g = ctx.createLinearGradient(0, y, 0, y + h); g.addColorStop(0, '#3B4E9E'); g.addColorStop(.55, '#C46A8E'); g.addColorStop(1, '#F2A86B');
  ctx.fillStyle = g; ctx.fillRect(x, y, w, h);
  ctx.fillStyle = '#FFE2A8'; ctx.beginPath(); ctx.arc(x + w * .68, y + h * .5, h * .14, 0, TAU); ctx.fill();
  const ridge = (yy, amp, col, s) => { const r = rng(s); ctx.fillStyle = col; ctx.beginPath(); ctx.moveTo(x, y + h); for (let i = 0; i <= 8; i++) ctx.lineTo(x + w * i / 8, y + h * yy - r() * h * amp); ctx.lineTo(x + w, y + h); ctx.closePath(); ctx.fill(); };
  ridge(.62, .16, '#5C3F7A', seed * 3 + 1); ridge(.74, .14, '#35275A', seed * 3 + 2); ridge(.86, .1, '#1D1838', seed * 3 + 3);
  ctx.restore();
}
/* 文章の行（太さの違う角丸の棒） */
function lines(ctx, x, y, w, n, { gap = 16, h = 7, col = C.bar2, seed = 3, last = .55 } = {}) {
  const r = rng(seed);
  for (let i = 0; i < n; i++) { const lw = i === n - 1 ? w * last : w * (.82 + r() * .18); fillRR(ctx, x, y + i * gap, lw, h, h / 2, col); }
}
/* 本文のある記事 */
function docContent(ctx, x, y, w, h) {
  text(ctx, 'Quarterly notes', x + 28, y + 34, { size: 20, weight: 700 });
  lines(ctx, x + 28, y + 62, 180, 1, { col: C.bar, h: 6 });
  lines(ctx, x + 28, y + 92, w * .48, 6, { seed: 11 });
  landscape(ctx, x + w * .58, y + 88, w * .36, 118, 2);
  lines(ctx, x + 28, y + 196, w - 56, 4, { seed: 5 });
  fillRR(ctx, x + 28, y + 270, w - 56, 64, 10, C.bar);
  fillRR(ctx, x + 44, y + 286, 32, 32, 8, C.accent);
  lines(ctx, x + 90, y + 290, w * .45, 2, { gap: 14, col: C.bar3, seed: 9 });
}
/* ダッシュボード（棒グラフと折れ線） */
function chartContent(ctx, x, y, w, h) {
  const cw = (w - 28 * 2 - 16 * 2) / 3, cols = [C.accent, C.violet, C.teal];
  for (let i = 0; i < 3; i++) {
    const cx = x + 28 + i * (cw + 16);
    fillRR(ctx, cx, y + 22, cw, 74, 10, C.winTop); ctx.strokeStyle = C.winLine; ctx.lineWidth = 1; rr(ctx, cx + .5, y + 22.5, cw - 1, 73, 10); ctx.stroke();
    fillRR(ctx, cx + 14, y + 38, 54, 6, 3, C.bar3);
    fillRR(ctx, cx + 14, y + 56, 70 + i * 12, 16, 5, cols[i]);
  }
  const gx = x + 28, gy = y + 116, gw = w - 56, gh = h - 136;
  fillRR(ctx, gx, gy, gw, gh, 10, C.winTop);
  const n = 12, bw = gw / n;
  for (let i = 0; i < n; i++) { const v = .3 + .55 * (.5 + .5 * Math.sin(i * .9 + 1)) * (.7 + hash(i * 7) * .3); fillRR(ctx, gx + i * bw + bw * .28, gy + gh - 16 - v * (gh - 40), bw * .44, v * (gh - 40), 4, i === 8 ? C.accent : C.bar3); }
  ctx.strokeStyle = C.violet; ctx.lineWidth = 2.5; ctx.lineJoin = 'round'; ctx.beginPath();
  for (let i = 0; i < n; i++) { const v = .45 + .3 * Math.sin(i * .7 + 2.4); const px = gx + i * bw + bw / 2, py = gy + gh - 16 - v * (gh - 40); i ? ctx.lineTo(px, py) : ctx.moveTo(px, py); }
  ctx.stroke();
}
/* チャット（画像を貼るとき用） */
function chatContent(ctx, x, y, w, h, msgs = []) {
  fillRR(ctx, x, y, 150, h, 0, '#171A23');
  for (let i = 0; i < 5; i++) { fillRR(ctx, x + 16, y + 20 + i * 34, 18, 18, 6, [C.accent, C.violet, C.teal, C.pink, C.yellow][i]); fillRR(ctx, x + 42, y + 26 + i * 34, 70 - (i % 3) * 12, 6, 3, i === 0 ? C.bar3 : C.bar2); }
  const mx = x + 170;
  let yy = y + 22;
  const bubble = (who, n, wide) => { fillRR(ctx, mx, yy, 26, 26, 13, who ? C.violet : C.teal); lines(ctx, mx + 38, yy + 3, wide, n, { gap: 14, h: 6, col: C.bar2, seed: yy | 0 }); yy += 24 + n * 14; };
  bubble(0, 2, w * .42); bubble(1, 1, w * .3);
  for (const m of msgs) m(ctx, mx, yy);
  fillRR(ctx, mx, y + h - 50, w - 190, 34, 10, C.winTop);
  ctx.strokeStyle = C.winLine; rr(ctx, mx + .5, y + h - 49.5, w - 191, 33, 10); ctx.stroke();
}
/* メモ（OCR の貼り付け先）。文字列 str を表示する */
function notesContent(ctx, x, y, w, h, str = '', caret = false) {
  const ls = str.split('\n');
  ls.forEach((l, i) => text(ctx, l, x + 24, y + 30 + i * 24, { size: 15, weight: 450, color: C.text }));
  if (caret) { const lw = textW(ctx, ls[ls.length - 1] || '', 15, 450); ctx.fillStyle = C.accent; ctx.fillRect(x + 24 + lw + 2, y + 30 + (ls.length - 1) * 24 - 9, 2, 18); }
}

/* ---------------- 窓 ---------------- */
/* 窓の枠。content(ctx, x, y, w, h) で中身を描く（タイトルバーの下が原点） */
function appWindow(ctx, { x, y, w, h, title = '', content = null, active = true, alpha = 1, highlight = 0, scale = 1 }) {
  withAlpha(ctx, alpha, () => {
    ctx.save();
    if (scale !== 1) { ctx.translate(x + w / 2, y + h / 2); ctx.scale(scale, scale); ctx.translate(-x - w / 2, -y - h / 2); }
    shadow(ctx, 40, 18, .5); fillRR(ctx, x, y, w, h, 12, C.win); noShadow(ctx);
    ctx.save(); rr(ctx, x, y, w, h, 12); ctx.clip();
    ctx.fillStyle = C.winTop; ctx.fillRect(x, y, w, 36);
    ctx.fillStyle = C.winLine; ctx.fillRect(x, y + 36, w, 1);
    ['#FF5F57', '#FEBC2E', '#28C840'].forEach((c, i) => { ctx.fillStyle = active ? c : '#3A3E4B'; ctx.beginPath(); ctx.arc(x + 20 + i * 20, y + 18, 6, 0, TAU); ctx.fill(); });
    if (title) text(ctx, title, x + w / 2, y + 18, { size: 13, weight: 600, color: C.sub, align: 'center' });
    if (content) content(ctx, x, y + 37, w, h - 37);
    ctx.restore();
    ctx.strokeStyle = C.winLine; ctx.lineWidth = 1; rr(ctx, x + .5, y + .5, w - 1, h - 1, 12); ctx.stroke();
    if (highlight > 0) { withAlpha(ctx, highlight, () => { fillRR(ctx, x, y, w, h, 12, 'rgba(91,156,255,.28)'); ctx.strokeStyle = C.accent; ctx.lineWidth = 3; rr(ctx, x + 1.5, y + 1.5, w - 3, h - 3, 11); ctx.stroke(); }); }
    ctx.restore();
  });
}

/* ---------------- デスクトップ ---------------- */
function wallpaper(ctx) {
  ctx.fillStyle = C.wall; ctx.fillRect(0, 0, LW, LH);
  let g = ctx.createRadialGradient(LW * .22, LH * .1, 0, LW * .22, LH * .1, LW * .7); g.addColorStop(0, C.wallGlow); g.addColorStop(1, 'rgba(13,16,32,0)');
  ctx.fillStyle = g; ctx.fillRect(0, 0, LW, LH);
  g = ctx.createRadialGradient(LW * .9, LH * .95, 0, LW * .9, LH * .95, LW * .55); g.addColorStop(0, C.wallGlow2); g.addColorStop(1, 'rgba(13,16,32,0)');
  ctx.fillStyle = g; ctx.fillRect(0, 0, LW, LH);
}
/* Kiritori のメニューバーのアイコン（ファインダーの四隅） */
function viewfinder(ctx, x, y, s = 16, col = C.text, lw = 1.6) {
  const h = s / 2, a = s * .32; ctx.strokeStyle = col; ctx.lineWidth = lw; ctx.lineCap = 'round'; ctx.lineJoin = 'round'; ctx.beginPath();
  [[-1, -1], [1, -1], [-1, 1], [1, 1]].forEach(([sx, sy]) => { ctx.moveTo(x + sx * h, y + sy * (h - a)); ctx.lineTo(x + sx * h, y + sy * h); ctx.lineTo(x + sx * (h - a), y + sy * h); });
  ctx.stroke(); ctx.fillStyle = col; ctx.beginPath(); ctx.arc(x, y, s * .1, 0, TAU); ctx.fill();
}
const MB_ICON = { x: 1010, y: 13 };   // メニューバーの Kiritori のアイコンの中心
function menubar(ctx, { iconOn = true, iconActive = 0, appTitle = 'Notes' } = {}) {
  ctx.fillStyle = C.menubar; ctx.fillRect(0, 0, LW, 26);
  ctx.fillStyle = C.text; ctx.beginPath(); ctx.arc(22, 13, 5.5, 0, TAU); ctx.fill();
  text(ctx, appTitle, 42, 13.5, { size: 13, weight: 700 });
  let mx = 42 + textW(ctx, appTitle, 13, 700) + 22;
  ['ファイル', '編集', '表示', 'ウインドウ'].forEach(s => { text(ctx, s, mx, 13.5, { size: 13, weight: 450, color: 'rgba(236,238,244,.85)' }); mx += textW(ctx, s, 13, 450) + 20; });
  if (iconActive > 0) withAlpha(ctx, iconActive, () => fillRR(ctx, MB_ICON.x - 15, 2, 30, 22, 6, 'rgba(255,255,255,.18)'));
  if (iconOn) viewfinder(ctx, MB_ICON.x, MB_ICON.y, 15);
  // 他のアイコン（汎用の形）
  ctx.strokeStyle = C.text; ctx.lineWidth = 1.6;
  ctx.beginPath(); ctx.arc(1050, 17, 9, -Math.PI * .78, -Math.PI * .22); ctx.stroke(); ctx.beginPath(); ctx.arc(1050, 17, 4.5, -Math.PI * .75, -Math.PI * .25); ctx.stroke();
  rr(ctx, 1076, 8, 20, 10, 3); ctx.stroke(); ctx.fillStyle = C.text; ctx.fillRect(1078.5, 10.5, 12, 5);
  text(ctx, '10:24', 1170, 13.5, { size: 13, weight: 500, align: 'right' });
}
function dock(ctx) {
  const n = 7, s = 42, g = 10, w = n * s + (n + 1) * g, x = (LW - w) / 2, y = LH - s - g * 2 - 8;
  fillRR(ctx, x, y, w, s + g * 2, 18, 'rgba(255,255,255,.08)');
  ctx.strokeStyle = 'rgba(255,255,255,.1)'; rr(ctx, x + .5, y + .5, w - 1, s + g * 2 - 1, 18); ctx.stroke();
  const cols = ['#5B9CFF', '#3ED38E', '#FFC94D', '#FF7AB6', '#9C7BFF', '#3CCFD0', '#6E7487'];
  cols.forEach((c, i) => { const ix = x + g + i * (s + g); fillRR(ctx, ix, y + g, s, s, 11, c); withAlpha(ctx, .25, () => fillRR(ctx, ix + 9, y + g + 9, s - 18, s - 18, 6, '#fff')); });
}
/* 既定の窓の配置 */
const WIN = {
  doc: { x: 64, y: 62, w: 600, h: 420, title: '', content: docContent },
  chart: { x: 640, y: 236, w: 500, h: 364, title: '', content: chartContent },
};
/* デスクトップ一式。wins を渡すと窓を差し替える */
function desktop(ctx, { wins = [WIN.doc, WIN.chart], bar = {}, showDock = true } = {}) {
  wallpaper(ctx);
  wins.forEach((w, i) => appWindow(ctx, { active: i === wins.length - 1, ...w }));
  if (showDock) dock(ctx);
  menubar(ctx, bar);
}
/* 画面の一部を画像として切り出す（撮った絵に使う）。draw(ctx) で描いた絵の rect を返す */
const SNAP = {};
function snap(key, draw, rect = { x: 0, y: 0, w: LW, h: LH }) {
  const k = key + JSON.stringify(rect); if (SNAP[k]) return SNAP[k];
  const full = mk(); const c = full.getContext('2d'); c.setTransform(SC, 0, 0, SC, 0, 0); draw(c);
  const out = mk(Math.round(rect.w * SC), Math.round(rect.h * SC));
  out.getContext('2d').drawImage(full, rect.x * SC, rect.y * SC, rect.w * SC, rect.h * SC, 0, 0, out.width, out.height);
  out.lw = rect.w; out.lh = rect.h;
  return SNAP[k] = out;
}

/* ---------------- カーソル ---------------- */
function cursor(ctx, x, y, { kind = 'arrow', press = 0, alpha = 1 } = {}) {
  withAlpha(ctx, alpha, () => {
    ctx.save(); ctx.translate(x, y);
    if (kind === 'arrow' || kind === 'drag') {
      const s = 1.15 * (1 - press * .1); ctx.scale(s, s);
      ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(0, 17.5); ctx.lineTo(4.3, 13.4); ctx.lineTo(7.2, 19.8); ctx.lineTo(10, 18.6); ctx.lineTo(7.2, 12.4); ctx.lineTo(13, 12.4); ctx.closePath();
      shadow(ctx, 6, 2, .4); ctx.fillStyle = '#fff'; ctx.fill(); noShadow(ctx);
      ctx.save(); ctx.translate(1.6, 3.6); ctx.scale(.74, .74);
      ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(0, 17.5); ctx.lineTo(4.3, 13.4); ctx.lineTo(7.2, 19.8); ctx.lineTo(10, 18.6); ctx.lineTo(7.2, 12.4); ctx.lineTo(13, 12.4); ctx.closePath();
      ctx.fillStyle = '#111'; ctx.fill(); ctx.restore();
    } else if (kind === 'cross') {
      const L = 11, g = 0;
      ctx.lineCap = 'butt';
      ctx.strokeStyle = 'rgba(0,0,0,.7)'; ctx.lineWidth = 3.5; ctx.beginPath(); ctx.moveTo(-L, 0); ctx.lineTo(L, 0); ctx.moveTo(0, -L); ctx.lineTo(0, L); ctx.stroke();
      ctx.strokeStyle = '#fff'; ctx.lineWidth = 1.5; ctx.beginPath(); ctx.moveTo(-L + 1, 0); ctx.lineTo(L - 1, 0); ctx.moveTo(0, -L + 1); ctx.lineTo(0, L - 1); ctx.stroke();
    } else if (kind === 'camera') {
      shadow(ctx, 6, 2, .4); fillRR(ctx, -11, -8, 22, 16, 4, '#fff'); noShadow(ctx);
      fillRR(ctx, -4, -11, 8, 4, 1.5, '#fff');
      ctx.fillStyle = '#111'; ctx.beginPath(); ctx.arc(0, 0, 5, 0, TAU); ctx.fill(); ctx.fillStyle = '#fff'; ctx.beginPath(); ctx.arc(0, 0, 2.6, 0, TAU); ctx.fill();
    }
    if (press > 0) withAlpha(ctx, press * .5, () => { ctx.strokeStyle = '#fff'; ctx.lineWidth = 1.5; ctx.beginPath(); ctx.arc(kind === 'cross' ? 0 : 2, kind === 'cross' ? 0 : 2, 14 + (1 - press) * 10, 0, TAU); ctx.stroke(); });
    ctx.restore();
  });
}
/* クリックの波紋。at 秒にクリックした位置 */
function ripple(ctx, t, x, y, at, col = '#fff') {
  const p = P(t, at, at + .45); if (p <= 0 || p >= 1) return;
  withAlpha(ctx, (1 - p) * .7, () => { ctx.strokeStyle = col; ctx.lineWidth = 2; ctx.beginPath(); ctx.arc(x, y, 6 + E.outCubic(p) * 22, 0, TAU); ctx.stroke(); });
}

/* ---------------- キーの表示（カメラの外に描く） ---------------- */
/* items = [{ at, until, keys: ['⌥','⇧','4'] }]。押している間、画面下の中央にキーを出す */
function keycaps(ctx, t, items, { y = LH - 118 } = {}) {
  for (const it of items) {
    const a = inout(t, it.at, it.until, .18, .22); if (a <= 0) continue;
    const s = lerp(.86, 1, spring(t - it.at, 1.4, 9)), ks = it.keys, kw = ks.map(k => Math.max(40, textW(ctx, k, 19, 600) + 24));
    const gap = 8, pad = 10, w = kw.reduce((a, b) => a + b, 0) + gap * (ks.length - 1) + pad * 2, h = 40 + pad * 2;
    withAlpha(ctx, a, () => {
      ctx.save(); ctx.translate(LW / 2, y); ctx.scale(s, s);
      shadow(ctx, 24, 10, .45); fillRR(ctx, -w / 2, -h / 2, w, h, 16, C.hud); noShadow(ctx);
      ctx.strokeStyle = C.hudLine; ctx.lineWidth = 1; rr(ctx, -w / 2 + .5, -h / 2 + .5, w - 1, h - 1, 16); ctx.stroke();
      let x = -w / 2 + pad;
      ks.forEach((k, i) => {
        const pk = spring(t - it.at - i * .06, 1.6, 9), down = 1 - pk;
        fillRR(ctx, x, -20 + 3, kw[i], 40, 9, '#0E1018');
        fillRR(ctx, x, -20 + down * 3, kw[i], 37, 9, '#3A3F50');
        text(ctx, k, x + kw[i] / 2, -1.5 + down * 3, { size: 19, weight: 600, align: 'center' });
        x += kw[i] + gap;
      });
      ctx.restore();
    });
  }
}

/* ---------------- 撮影まわり ---------------- */
/* 止まった画面の上で範囲を選ぶ。r = {x,y,w,h}（負の幅でもよい） */
function norm(r) { return { x: Math.min(r.x, r.x + r.w), y: Math.min(r.y, r.y + r.h), w: Math.abs(r.w), h: Math.abs(r.h) }; }
function dimOutside(ctx, r, a = .5) {
  ctx.save(); ctx.fillStyle = `rgba(4,6,14,${a})`; ctx.beginPath(); ctx.rect(0, 0, LW, LH);
  if (r && r.w > 0 && r.h > 0) ctx.rect(r.x + r.w, r.y, -r.w, r.h);
  ctx.fill('evenodd'); ctx.restore();
}
function selection(ctx, rect, { dim = .5, label = true, alpha = 1, handles = false } = {}) {
  const r = norm(rect);
  withAlpha(ctx, alpha, () => {
    dimOutside(ctx, r, dim);
    if (r.w < 1 || r.h < 1) return;
    ctx.strokeStyle = '#fff'; ctx.lineWidth = 1.5; ctx.strokeRect(r.x, r.y, r.w, r.h);
    if (handles) for (const [hx, hy] of [[0, 0], [1, 0], [0, 1], [1, 1], [.5, 0], [.5, 1], [0, .5], [1, .5]]) { ctx.fillStyle = '#fff'; ctx.beginPath(); ctx.arc(r.x + r.w * hx, r.y + r.h * hy, 4, 0, TAU); ctx.fill(); }
    if (label && r.w > 30) {
      const s = `${Math.round(r.w * 2)} × ${Math.round(r.h * 2)}`, w = textW(ctx, s, 12, 600, MONO) + 16;
      const ly = r.y + r.h + 24 < LH - 6 ? r.y + r.h + 10 : r.y + r.h - 32;
      fillRR(ctx, r.x + r.w / 2 - w / 2, ly, w, 22, 7, 'rgba(10,12,20,.85)');
      text(ctx, s, r.x + r.w / 2, ly + 11.5, { size: 12, weight: 600, fam: MONO, align: 'center' });
    }
  });
}
/* シャッターの光 */
function flash(ctx, t, at, max = .55) { const f = 1 - P(t, at, at + .28); if (t < at || f <= 0) return; ctx.fillStyle = `rgba(255,255,255,${E.inCubic(f) * max})`; ctx.fillRect(0, 0, LW, LH); }

/* ---------------- サムネイル（撮った直後に隅へ出る） ---------------- */
const THUMB = { x: 22, maxW: 230, maxH: 150, bottom: 22 };
function thumbRect(img) {
  const s = Math.min(THUMB.maxW / img.lw, THUMB.maxH / img.lh), w = img.lw * s, h = img.lh * s;
  return { x: THUMB.x, y: LH - THUMB.bottom - h, w, h };
}
/* from: 撮った範囲（そこから隅へ飛ぶ）。at: 撮った時刻。hover 0..1。out: 閉じ始める時刻。outDir: -1 で左へ */
function thumbnail(ctx, t, img, { at, from = null, hover = 0, out = null, outDir = -1, pressed = null, offset = [0, 0] }) {
  if (t < at) return null;
  const r = thumbRect(img);
  let x = r.x, y = r.y, w = r.w, h = r.h, a = 1;
  if (from) {
    const p = E.inOutQuart(P(t, at, at + .55));
    x = lerp(from.x, r.x, p); y = lerp(from.y, r.y, p); w = lerp(from.w, r.w, p); h = lerp(from.h, r.h, p);
  } else {
    const p = spring(t - at, 1.1, 7); x = lerp(-r.w - 30, r.x, p);
  }
  if (out !== null) { const p = E.inCubic(P(t, out, out + .35)); x += outDir * p * (r.w + 60); a = 1 - p * .3; }
  x += offset[0]; y += offset[1];
  withAlpha(ctx, a, () => {
    shadow(ctx, 28, 12, .55); fillRR(ctx, x, y, w, h, 10, '#000'); noShadow(ctx);
    ctx.save(); rr(ctx, x, y, w, h, 10); ctx.clip(); ctx.drawImage(img, x, y, w, h);
    if (hover > 0) {
      withAlpha(ctx, hover, () => {
        ctx.fillStyle = 'rgba(8,10,18,.55)'; ctx.fillRect(x, y, w, h);
        const bw = 78, bh = 28, cx = x + w / 2, cy = y + h / 2;
        ['コピー', '保存'].forEach((s, i) => { const by = cy - bh - 4 + i * (bh + 8); const pr = pressed === s ? .85 : 1; fillRR(ctx, cx - bw / 2 * pr, by + bh * (1 - pr) / 2, bw * pr, bh * pr, bh / 2, 'rgba(255,255,255,.2)'); text(ctx, s, cx, by + bh / 2, { size: 12.5, weight: 600, align: 'center' }); });
        const sb = (gx, gy, g) => { fillRR(ctx, gx - 11, gy - 11, 22, 22, 11, pressed === g ? 'rgba(255,255,255,.45)' : 'rgba(255,255,255,.2)'); glyph(ctx, g, gx, gy, 11, '#fff'); };
        sb(x + 18, y + 18, 'close'); sb(x + w - 18, y + 18, 'pin'); sb(x + w - 18, y + h - 18, 'pencil');
      });
    }
    ctx.restore();
    ctx.strokeStyle = 'rgba(255,255,255,.16)'; ctx.lineWidth = 1; rr(ctx, x + .5, y + .5, w - 1, h - 1, 10); ctx.stroke();
  });
  return { x, y, w, h };
}
/* 画面下の短い知らせ */
function toast(ctx, t, { at, until, label, icon = 'check' }) {
  const a = inout(t, at, until, .2, .25); if (a <= 0) return;
  const w = textW(ctx, label, 13.5, 600) + 56, h = 36, y = LH - 150 + (1 - E.outCubic(P(t, at, at + .3))) * 14;
  withAlpha(ctx, a, () => {
    shadow(ctx, 20, 8, .4); fillRR(ctx, LW / 2 - w / 2, y, w, h, 18, C.hud); noShadow(ctx);
    ctx.strokeStyle = C.hudLine; rr(ctx, LW / 2 - w / 2 + .5, y + .5, w - 1, h - 1, 18); ctx.stroke();
    glyph(ctx, icon, LW / 2 - w / 2 + 22, y + h / 2, 13, C.green);
    text(ctx, label, LW / 2 - w / 2 + 38, y + h / 2 + .5, { size: 13.5, weight: 600 });
  });
}

/* ---------------- メニュー・トグル ---------------- */
/* プルダウンのメニュー。items は文字列か { label, key, icon, sep, dim, check }。
   hover: 強調する項目の番号（小数なら隣との間を滑らかに動く）。p: 開き具合 0..1。戻り値は各項目の中心 y と枠 */
function menu(ctx, x, y, items, { hover = -1, p = 1, minW = 200, align = 'left' } = {}) {
  const ih = 26, pad = 6, sh = 11;
  let w = minW; for (const it of items) { if (typeof it === 'string' || !it.sep) { const o = typeof it === 'string' ? { label: it } : it; w = Math.max(w, textW(ctx, o.label, 13.5, 500) + (o.key ? textW(ctx, o.key, 13, 500) + 40 : 0) + (o.icon ? 30 : 0) + 34); } }
  const ys = []; let h = pad; for (const it of items) { if (it.sep) { h += sh; ys.push(null); } else { ys.push(y + h + ih / 2); h += ih; } } h += pad;
  if (align === 'right') x -= w;
  x = clamp(x, 8, LW - w - 8);   // 画面からはみ出さない
  if (p <= 0) return { ys, rect: { x, y, w, h } };
  withAlpha(ctx, E.outCubic(clamp(p * 1.6)), () => {
    ctx.save(); ctx.beginPath(); ctx.rect(x - 40, y - 4, w + 80, (h + 50) * E.outQuart(p)); ctx.clip();
    shadow(ctx, 30, 12, .5); fillRR(ctx, x, y, w, h, 10, 'rgba(32,35,46,.97)'); noShadow(ctx);
    ctx.strokeStyle = 'rgba(255,255,255,.12)'; ctx.lineWidth = 1; rr(ctx, x + .5, y + .5, w - 1, h - 1, 10); ctx.stroke();
    // 強調の帯（項目の間を滑る）
    // hover は items の番号。区切りをまたぐときは、区切りの次の項目へ滑らせる
    let hi = -1;
    if (hover >= 0) {
      const i0 = Math.floor(hover), f = hover - i0; let j = i0 + 1; while (j < ys.length && ys[j] == null) j++;
      const a = ys[i0], b = j < ys.length ? ys[j] : a;
      if (a != null) { const hy = lerp(a, b, f); fillRR(ctx, x + 5, hy - ih / 2, w - 10, ih, 6, C.accent); hi = f < .5 ? i0 : j; }
    }
    items.forEach((it, i) => {
      if (it.sep) { ctx.fillStyle = 'rgba(255,255,255,.1)'; ctx.fillRect(x + 12, ys[i - 1] + ih / 2 + sh / 2, w - 24, 1); return; }
      const o = typeof it === 'string' ? { label: it } : it, cy = ys[i], col = o.dim ? C.faint : C.text;
      let tx = x + 14;
      if (o.check) glyph(ctx, 'check', tx + 6, cy, 11, col, 1.8);
      if (o.icon) { glyph(ctx, o.icon, tx + 8, cy, 13, col, 1.5); tx += 26; } else if (o.check !== undefined) tx += 18;
      text(ctx, o.label, tx, cy + .5, { size: 13.5, weight: 500, color: col });
      if (o.key) text(ctx, o.key, x + w - 14, cy + .5, { size: 13, weight: 500, color: i === hi ? 'rgba(255,255,255,.85)' : C.sub, align: 'right' });
    });
    ctx.restore();
  });
  return { ys, rect: { x, y, w, h } };
}
/* メニューバーの Kiritori のメニュー（実アプリと同じ順と文言）。pinned: 固定表示が出ている間の項目も出す */
function kiritoriMenu(pinned = false) {
  return [
    { label: '範囲を撮影', key: '⌥⇧4', icon: 'dashed' },
    { label: 'ウィンドウを撮影', key: '⌥⇧5', icon: 'window' },
    { label: '全画面を撮影', key: '⌥⇧3', icon: 'display' },
    { label: '前回と同じ範囲を撮影', key: '⌥⇧6', icon: 'repeat' },
    { sep: true },
    { label: '文字を読み取る（OCR）', key: '⌥⇧2', icon: 'ocr' },
    { label: 'クリップボードの画像に注釈', icon: 'pencil' },
    { label: '画像を固定表示…', icon: 'pin' },
    ...(pinned ? [{ label: '固定表示のロックを解除', icon: 'unlock' }, { label: '固定表示をすべて閉じる', icon: 'close' }] : []),
    { sep: true },
    { label: '履歴', key: '⌥⇧1', icon: 'clock' },
    { label: '閉じたサムネイルを戻す', icon: 'undo' },
    { sep: true },
    { label: '設定…', icon: 'gear' },
    { sep: true },
    { label: 'Kiritori を終了' },
  ];
}
const menuIndex = (items, label) => items.findIndex(it => it.label === label);

/* トグル。on は 0..1（途中の値で滑らかに切り替わる） */
function toggle(ctx, x, y, on, { w = 38, h = 22 } = {}) {
  const k = clamp(on); ctx.save();
  fillRR(ctx, x, y, w, h, h / 2, C.bar2); withAlpha(ctx, k, () => fillRR(ctx, x, y, w, h, h / 2, C.accent));
  shadow(ctx, 4, 1, .35); ctx.fillStyle = '#fff'; ctx.beginPath(); ctx.arc(x + h / 2 + (w - h) * k, y + h / 2, h / 2 - 2, 0, TAU); ctx.fill(); noShadow(ctx);
  ctx.restore();
}

/* ---------------- 記号（SF Symbols の代わりの簡単な形） ---------------- */
function glyph(ctx, name, x, y, s = 14, col = C.text, lw = 1.7) {
  ctx.save(); ctx.translate(x, y); ctx.strokeStyle = col; ctx.fillStyle = col; ctx.lineWidth = lw; ctx.lineCap = 'round'; ctx.lineJoin = 'round';
  const h = s / 2; ctx.beginPath();
  switch (name) {
    case 'close': ctx.moveTo(-h * .6, -h * .6); ctx.lineTo(h * .6, h * .6); ctx.moveTo(h * .6, -h * .6); ctx.lineTo(-h * .6, h * .6); ctx.stroke(); break;
    case 'check': ctx.moveTo(-h * .7, 0); ctx.lineTo(-h * .15, h * .55); ctx.lineTo(h * .75, -h * .55); ctx.stroke(); break;
    case 'pin': ctx.moveTo(0, h * .95); ctx.lineTo(0, h * .1); ctx.stroke(); ctx.beginPath(); ctx.moveTo(-h * .65, h * .1); ctx.lineTo(h * .65, h * .1); ctx.lineTo(h * .4, -h * .25); ctx.lineTo(h * .4, -h * .9); ctx.lineTo(-h * .4, -h * .9); ctx.lineTo(-h * .4, -h * .25); ctx.closePath(); ctx.stroke(); break;
    case 'pencil': ctx.moveTo(-h * .8, h * .8); ctx.lineTo(-h * .55, h * .1); ctx.lineTo(h * .35, -h * .8); ctx.lineTo(h * .8, -h * .35); ctx.lineTo(-h * .1, h * .55); ctx.closePath(); ctx.stroke(); break;
    case 'select': ctx.moveTo(-h * .5, -h * .8); ctx.lineTo(-h * .5, h * .7); ctx.lineTo(-h * .1, h * .3); ctx.lineTo(h * .25, h * .9); ctx.lineTo(h * .45, h * .8); ctx.lineTo(h * .1, h * .2); ctx.lineTo(h * .6, h * .2); ctx.closePath(); ctx.stroke(); break;
    case 'arrow': ctx.moveTo(-h * .75, h * .75); ctx.lineTo(h * .7, -h * .7); ctx.moveTo(h * .7, -h * .7); ctx.lineTo(-h * .05, -h * .7); ctx.moveTo(h * .7, -h * .7); ctx.lineTo(h * .7, h * .05); ctx.stroke(); break;
    case 'line': ctx.moveTo(-h * .75, h * .75); ctx.lineTo(h * .75, -h * .75); ctx.stroke(); break;
    case 'rect': ctx.rect(-h * .85, -h * .6, h * 1.7, h * 1.2); ctx.stroke(); break;
    case 'rectFill': ctx.rect(-h * .85, -h * .6, h * 1.7, h * 1.2); ctx.fill(); break;
    case 'ellipse': ctx.ellipse(0, 0, h * .85, h * .65, 0, 0, TAU); ctx.stroke(); break;
    case 'pen': ctx.moveTo(-h * .8, h * .3); ctx.bezierCurveTo(-h * .3, -h * .9, h * .1, h * .9, h * .8, -h * .3); ctx.stroke(); break;
    case 'highlighter': ctx.lineWidth = lw * 2.6; ctx.globalAlpha = .6; ctx.moveTo(-h * .75, h * .3); ctx.lineTo(h * .75, -h * .3); ctx.stroke(); break;
    case 'text': ctx.moveTo(-h * .7, -h * .7); ctx.lineTo(h * .7, -h * .7); ctx.moveTo(0, -h * .7); ctx.lineTo(0, h * .8); ctx.stroke(); break;
    case 'counter': ctx.arc(0, 0, h * .85, 0, TAU); ctx.stroke(); ctx.font = font(s * .7, 700); ctx.textAlign = 'center'; ctx.textBaseline = 'middle'; ctx.fillText('1', 0, s * .03); break;
    case 'mosaic': for (let i = 0; i < 3; i++) for (let j = 0; j < 3; j++) { ctx.globalAlpha = (i + j) % 2 ? .45 : 1; ctx.fillRect(-h * .85 + i * h * .58, -h * .85 + j * h * .58, h * .5, h * .5); } break;
    case 'blur': ctx.moveTo(0, -h * .9); ctx.bezierCurveTo(h * .9, h * .1, h * .6, h * .9, 0, h * .9); ctx.bezierCurveTo(-h * .6, h * .9, -h * .9, h * .1, 0, -h * .9); ctx.stroke(); break;
    case 'spotlight': ctx.arc(0, 0, h * .85, 0, TAU); ctx.stroke(); ctx.beginPath(); ctx.arc(0, 0, h * .35, 0, TAU); ctx.fill(); break;
    case 'crop': ctx.moveTo(-h * .5, -h * .95); ctx.lineTo(-h * .5, h * .5); ctx.lineTo(h * .95, h * .5); ctx.moveTo(-h * .95, -h * .5); ctx.lineTo(h * .5, -h * .5); ctx.lineTo(h * .5, h * .95); ctx.stroke(); break;
    case 'copy': rr(ctx, -h * .45, -h * .85, h * 1.3, h * 1.3, 2); ctx.stroke(); ctx.beginPath(); ctx.moveTo(-h * .85, -h * .3); ctx.lineTo(-h * .85, h * .85); ctx.lineTo(h * .3, h * .85); ctx.stroke(); break;
    case 'save': ctx.moveTo(0, -h * .9); ctx.lineTo(0, h * .35); ctx.moveTo(-h * .5, -h * .15); ctx.lineTo(0, h * .35); ctx.lineTo(h * .5, -h * .15); ctx.moveTo(-h * .85, h * .9); ctx.lineTo(h * .85, h * .9); ctx.stroke(); break;
    case 'star': for (let k = 0; k < 10; k++) { const r = k % 2 ? h * .42 : h, a = -Math.PI / 2 + k * Math.PI / 5; k ? ctx.lineTo(Math.cos(a) * r, Math.sin(a) * r) : ctx.moveTo(Math.cos(a) * r, Math.sin(a) * r); } ctx.closePath(); ctx.stroke(); break;
    case 'starFill': for (let k = 0; k < 10; k++) { const r = k % 2 ? h * .42 : h, a = -Math.PI / 2 + k * Math.PI / 5; k ? ctx.lineTo(Math.cos(a) * r, Math.sin(a) * r) : ctx.moveTo(Math.cos(a) * r, Math.sin(a) * r); } ctx.closePath(); ctx.fill(); break;
    case 'search': ctx.arc(-h * .15, -h * .15, h * .6, 0, TAU); ctx.moveTo(h * .3, h * .3); ctx.lineTo(h * .85, h * .85); ctx.stroke(); break;
    case 'gear': for (let k = 0; k < 8; k++) { const a = k / 8 * TAU; ctx.moveTo(Math.cos(a) * h * .55, Math.sin(a) * h * .55); ctx.lineTo(Math.cos(a) * h * .95, Math.sin(a) * h * .95); } ctx.stroke(); ctx.beginPath(); ctx.arc(0, 0, h * .55, 0, TAU); ctx.stroke(); break;
    case 'lock': rr(ctx, -h * .75, -h * .1, h * 1.5, h * 1.05, 2); ctx.fill(); ctx.beginPath(); ctx.arc(0, -h * .1, h * .48, Math.PI, 0); ctx.stroke(); break;
    case 'unlock': rr(ctx, -h * .75, -h * .1, h * 1.5, h * 1.05, 2); ctx.fill(); ctx.beginPath(); ctx.arc(h * .45, -h * .3, h * .48, Math.PI, -.2); ctx.stroke(); break;
    case 'window': rr(ctx, -h * .9, -h * .7, h * 1.8, h * 1.4, 2); ctx.stroke(); ctx.beginPath(); ctx.moveTo(-h * .9, -h * .3); ctx.lineTo(h * .9, -h * .3); ctx.stroke(); break;
    case 'display': rr(ctx, -h * .9, -h * .75, h * 1.8, h * 1.2, 2); ctx.stroke(); ctx.beginPath(); ctx.moveTo(-h * .4, h * .85); ctx.lineTo(h * .4, h * .85); ctx.stroke(); break;
    case 'dashed': ctx.setLineDash([2.5, 2.5]); ctx.rect(-h * .85, -h * .65, h * 1.7, h * 1.3); ctx.stroke(); ctx.setLineDash([]); break;
    case 'repeat': ctx.arc(0, 0, h * .75, -Math.PI * .1, Math.PI * 1.5); ctx.stroke(); ctx.beginPath(); ctx.moveTo(0, -h * 1.05); ctx.lineTo(h * .35, -h * .75); ctx.lineTo(0, -h * .45); ctx.stroke(); break;
    case 'ocr': [[-1, -1], [1, -1], [-1, 1], [1, 1]].forEach(([sx, sy]) => { ctx.moveTo(sx * h * .9, sy * h * .4); ctx.lineTo(sx * h * .9, sy * h * .9); ctx.lineTo(sx * h * .4, sy * h * .9); }); ctx.moveTo(-h * .4, -h * .2); ctx.lineTo(h * .4, -h * .2); ctx.moveTo(-h * .4, h * .2); ctx.lineTo(h * .2, h * .2); ctx.stroke(); break;
    case 'clock': ctx.arc(0, 0, h * .85, 0, TAU); ctx.moveTo(0, -h * .5); ctx.lineTo(0, 0); ctx.lineTo(h * .35, h * .25); ctx.stroke(); break;
    case 'undo': ctx.arc(h * .1, h * .15, h * .6, -Math.PI * .5, Math.PI * .6); ctx.moveTo(h * .1, -h * .45); ctx.lineTo(-h * .7, -h * .45); ctx.moveTo(-h * .35, -h * .8); ctx.lineTo(-h * .7, -h * .45); ctx.lineTo(-h * .35, -h * .1); ctx.stroke(); break;
    case 'drag': for (let i = -1; i <= 1; i++) for (let j = -1; j <= 1; j += 2) { ctx.beginPath(); ctx.arc(j * h * .3, i * h * .55, h * .15, 0, TAU); ctx.fill(); } break;
  }
  ctx.restore();
}

/* ---------------- 注釈 ---------------- */
function arrowShape(ctx, x1, y1, x2, y2, { col = C.red, w = 6, p = 1 } = {}) {
  if (p <= 0) return; x2 = lerp(x1, x2, p); y2 = lerp(y1, y2, p);
  const a = Math.atan2(y2 - y1, x2 - x1), L = Math.hypot(x2 - x1, y2 - y1), hl = Math.min(w * 4, L * .5), hw = w * 2.4;
  ctx.save(); ctx.translate(x1, y1); ctx.rotate(a); shadow(ctx, 4, 1, .3);
  ctx.fillStyle = col; ctx.beginPath(); ctx.moveTo(0, -w * .22); ctx.lineTo(L - hl, -w * .5); ctx.lineTo(L - hl, -hw); ctx.lineTo(L, 0); ctx.lineTo(L - hl, hw); ctx.lineTo(L - hl, w * .5); ctx.lineTo(0, w * .22); ctx.closePath(); ctx.fill();
  noShadow(ctx); ctx.restore();
}
function rectShape(ctx, r, { col = C.red, w = 4, p = 1, fill = false, radius = 4 } = {}) {
  r = norm(r); if (p <= 0) return; ctx.save(); shadow(ctx, 4, 1, .25);
  if (fill) { fillRR(ctx, r.x, r.y, r.w, r.h, radius, col); }
  else { ctx.strokeStyle = col; ctx.lineWidth = w; ctx.lineJoin = 'round'; rr(ctx, r.x, r.y, r.w, r.h, radius); ctx.setLineDash([2 * (r.w + r.h) * p, 1e5]); ctx.stroke(); ctx.setLineDash([]); }
  noShadow(ctx); ctx.restore();
}
function ellipseShape(ctx, r, { col = C.red, w = 4, p = 1 } = {}) {
  r = norm(r); if (p <= 0) return; ctx.save(); shadow(ctx, 4, 1, .25); ctx.strokeStyle = col; ctx.lineWidth = w;
  ctx.beginPath(); ctx.ellipse(r.x + r.w / 2, r.y + r.h / 2, r.w / 2, r.h / 2, 0, -Math.PI / 2, -Math.PI / 2 + TAU * p); ctx.stroke(); noShadow(ctx); ctx.restore();
}
function counterBadge(ctx, x, y, n, { col = C.red, s = 1, r = 15 } = {}) {
  if (s <= 0) return; ctx.save(); ctx.translate(x, y); ctx.scale(s, s); shadow(ctx, 6, 2, .35);
  ctx.fillStyle = col; ctx.beginPath(); ctx.arc(0, 0, r, 0, TAU); ctx.fill(); noShadow(ctx);
  ctx.strokeStyle = '#fff'; ctx.lineWidth = 2; ctx.stroke();
  text(ctx, String(n), 0, 1, { size: r * 1.05, weight: 700, align: 'center' }); ctx.restore();
}
function labelText(ctx, s, x, y, { col = C.red, size = 22, n = null, caret = false } = {}) {
  const str = n === null ? s : s.slice(0, n);
  ctx.save(); ctx.font = font(size, 700); ctx.lineJoin = 'round'; ctx.textBaseline = 'middle'; ctx.textAlign = 'left';
  ctx.strokeStyle = '#fff'; ctx.lineWidth = size * .22; ctx.strokeText(str, x, y); ctx.fillStyle = col; ctx.fillText(str, x, y);
  if (caret) { const w = ctx.measureText(str).width; ctx.fillStyle = C.accent; ctx.fillRect(x + w + 2, y - size * .6, 2, size * 1.2); }
  ctx.restore();
}
/* モザイク：img の (dx,dy,dw,dh) に描かれている絵のうち、r の範囲をブロックの平均色で塗る */
function mosaic(ctx, img, dest, r, { block = 12, p = 1 } = {}) {
  r = norm(r); if (r.w < 2 || r.h < 2 || p <= 0) return;
  const sx = img.width / dest.w, sy = img.height / dest.h;
  const bw = Math.max(1, Math.round(r.w / block)), bh = Math.max(1, Math.round(r.h / block));
  const small = mk(bw, bh), s = small.getContext('2d'); s.imageSmoothingEnabled = true; s.imageSmoothingQuality = 'high';
  s.drawImage(img, (r.x - dest.x) * sx, (r.y - dest.y) * sy, r.w * sx, r.h * sy, 0, 0, bw, bh);
  ctx.save(); ctx.globalAlpha *= p; ctx.imageSmoothingEnabled = false; ctx.drawImage(small, r.x, r.y, r.w, r.h); ctx.restore();
}
function blurRegion(ctx, img, dest, r, { amount = 8, p = 1 } = {}) {
  r = norm(r); if (r.w < 2 || r.h < 2 || p <= 0) return;
  const sx = img.width / dest.w, sy = img.height / dest.h, k = .25;
  const pad = 20, tmp = mk(Math.ceil((r.w + pad * 2) * k), Math.ceil((r.h + pad * 2) * k)), c = tmp.getContext('2d');
  c.filter = `blur(${amount * k * p}px)`; c.drawImage(img, (r.x - pad - dest.x) * sx, (r.y - pad - dest.y) * sy, (r.w + pad * 2) * sx, (r.h + pad * 2) * sy, 0, 0, tmp.width, tmp.height);
  ctx.save(); rr(ctx, r.x, r.y, r.w, r.h, 3); ctx.clip(); ctx.drawImage(tmp, r.x - pad, r.y - pad, r.w + pad * 2, r.h + pad * 2); ctx.restore();
}
function spotlight(ctx, area, r, { a = .55, p = 1 } = {}) {
  r = norm(r); if (p <= 0) return;
  ctx.save(); ctx.beginPath(); ctx.rect(area.x, area.y, area.w, area.h); ctx.roundRect(r.x + r.w, r.y, -r.w, r.h, 6);
  ctx.fillStyle = `rgba(0,0,0,${a * p})`; ctx.fill('evenodd'); ctx.restore();
}
/* 選んだ注釈の枠とハンドル */
function selBox(ctx, r, a = 1) {
  r = norm(r); withAlpha(ctx, a, () => {
    ctx.strokeStyle = C.accent; ctx.lineWidth = 1.5; ctx.setLineDash([5, 4]); ctx.strokeRect(r.x - 6, r.y - 6, r.w + 12, r.h + 12); ctx.setLineDash([]);
    for (const [hx, hy] of [[0, 0], [1, 0], [0, 1], [1, 1]]) { const x = r.x - 6 + (r.w + 12) * hx, y = r.y - 6 + (r.h + 12) * hy; ctx.fillStyle = '#fff'; ctx.fillRect(x - 4, y - 4, 8, 8); ctx.strokeStyle = C.accent; ctx.strokeRect(x - 4, y - 4, 8, 8); }
  });
}

/* ---------------- エディタの窓 ---------------- */
const TOOLS = ['select', 'arrow', 'line', 'rect', 'rectFill', 'ellipse', 'pen', 'highlighter', 'text', 'counter', 'mosaic', 'blur', 'spotlight', 'crop'];
const SWATCH = [C.red, C.yellow, C.green, C.accent, '#fff'];
/* 窓と道具のバーを描き、画像を置く場所（論理座標）を返す。tool: 選んでいる道具。color: 選んでいる色 */
function editorFrame(ctx, { x = 150, y = 70, w = 900, h = 590, tool = 'arrow', color = C.red, img, alpha = 1, scale = 1, hoverTool = null } = {}) {
  let area = null;
  appWindow(ctx, {
    x, y, w, h, alpha, scale, content: (c, cx, cy, cw, ch) => {
      // 道具のバー
      fillRR(c, cx, cy, cw, 52, 0, C.winTop); c.fillStyle = C.winLine; c.fillRect(cx, cy + 52, cw, 1);
      const bs = 34, gap = 4, n = TOOLS.length, tw = n * bs + (n - 1) * gap, tx = cx + 22;
      TOOLS.forEach((g, i) => {
        const bx = tx + i * (bs + gap), on = g === tool;
        if (on) fillRR(c, bx, cy + 9, bs, bs, 8, C.accent); else if (g === hoverTool) fillRR(c, bx, cy + 9, bs, bs, 8, 'rgba(255,255,255,.1)');
        glyph(c, g, bx + bs / 2, cy + 9 + bs / 2, 15, on ? '#fff' : 'rgba(236,238,244,.78)');
      });
      const sx = tx + tw + 18; c.fillStyle = C.winLine; c.fillRect(sx - 9, cy + 14, 1, 24);
      SWATCH.forEach((col, i) => { const px = sx + 10 + i * 24; c.fillStyle = col; c.beginPath(); c.arc(px, cy + 26, 8, 0, TAU); c.fill(); if (col === color) { c.strokeStyle = '#fff'; c.lineWidth = 2; c.beginPath(); c.arc(px, cy + 26, 11.5, 0, TAU); c.stroke(); } });
      glyph(c, 'drag', cx + cw - 22, cy + 26, 14, C.sub);
      // 画像
      c.fillStyle = '#12141B'; c.fillRect(cx, cy + 53, cw, ch - 53);
      if (img) {
        const pad = 34, aw = cw - pad * 2, ah = ch - 53 - pad * 2, s = Math.min(aw / img.lw, ah / img.lh), iw = img.lw * s, ih = img.lh * s;
        area = { x: cx + (cw - iw) / 2, y: cy + 53 + (ch - 53 - ih) / 2, w: iw, h: ih };
        shadow(c, 20, 6, .5); c.fillStyle = '#000'; c.fillRect(area.x, area.y, area.w, area.h); noShadow(c);
        c.drawImage(img, area.x, area.y, area.w, area.h);
      }
    }
  });
  return { area, toolPos: g => { const i = TOOLS.indexOf(g); return [x + 22 + i * 38 + 17, y + 37 + 9 + 17]; }, swatchPos: col => { const i = SWATCH.indexOf(col); return [x + 22 + TOOLS.length * 38 - 4 + 18 + 10 + i * 24, y + 37 + 26]; } };
}

/* ---------------- 合成 ---------------- */
let CLIPDEF = null;
function CLIP(def) { CLIPDEF = { loop: 0, camera: null, overlay: null, ...def }; }
const layer = mk(), lctx = layer.getContext('2d');
function drawAt(ctx, t) {
  const d = CLIPDEF;
  ctx.setTransform(1, 0, 0, 1, 0, 0); ctx.globalAlpha = 1; ctx.fillStyle = '#000'; ctx.fillRect(0, 0, CW, CH);
  ctx.setTransform(SC, 0, 0, SC, 0, 0);
  ctx.save();
  if (d.camera) { let [z, fx, fy] = d.camera(t); z = Math.max(1, z); fx = clamp(fx, LW / 2 / z, LW - LW / 2 / z); fy = clamp(fy, LH / 2 / z, LH - LH / 2 / z); ctx.translate(LW / 2, LH / 2); ctx.scale(z, z); ctx.translate(-fx, -fy); }   // 画面の外が見えないように寄せる
  d.world(ctx, t);
  ctx.restore();
  if (d.overlay) { ctx.save(); d.overlay(ctx, t); ctx.restore(); }
}
let FIRST = null;
function renderFrame(fr) {
  const d = CLIPDEF, t = fr / FPS;
  drawAt(octx, t);
  const lp = P(t, d.dur - d.loop, d.dur);
  if (lp > 0) {
    if (!FIRST) { FIRST = mk(); drawAt(FIRST.getContext('2d'), 0); }
    octx.setTransform(1, 0, 0, 1, 0, 0); octx.globalAlpha = E.inOutCubic(lp); octx.drawImage(FIRST, 0, 0); octx.globalAlpha = 1;
  }
}

/* ---------------- 起動 ---------------- */
window.READY = false;
window.addEventListener('load', () => {
  Promise.all([document.fonts.load(font(20, 500)), document.fonts.load(font(20, 700)), document.fonts.load(font(20, 500, MONO)), document.fonts.load('500 20px "Hiragino Sans"')]).then(() => {
    window.META = { dur: CLIPDEF.dur, fps: FPS, w: CW, h: CH };
    window.READY = true;
    if (!/capture/.test(location.hash)) { const st = performance.now(); const loop = () => { renderFrame(Math.floor(((performance.now() - st) / 1000 % CLIPDEF.dur) * FPS)); requestAnimationFrame(loop); }; loop(); }
  });
});
window.grab = (fr, type = 'image/png', qq) => { renderFrame(fr); return canvas.toDataURL(type, qq); };
