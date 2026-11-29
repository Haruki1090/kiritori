/* 履歴の検索と絞り込み：「請求」と入れる → 画像の中の文字に下線 → お気に入りで絞る → 戻す */
(() => {
  const HOME = [760, 520];
  const ITEMS = [{ k: 'land1', s: 0 }, { k: 'inv', v: '¥128,000', s: 0 }, { k: 'chart', s: 0 }, { k: 'doc', s: 0 }, { k: 'inv', v: '¥54,300', s: 0 }, { k: 'land2', s: 1 }, { k: 'inv', v: '¥9,800', s: 1 }, { k: 'chart', s: 1 }];
  const ALL = [0, 1, 2, 3, 4, 5, 6, 7], INV = [1, 4, 6];
  const STATES = [{ t0: -1, ids: ALL }, { t0: 1.15, ids: INV }, { t0: 3.5, ids: [4] }, { t0: 4.7, ids: INV }, { t0: 5.55, ids: ALL }];
  /* ---- 履歴の窓（このファイルの中だけで使う部品） ---- */
  const WINR = { x: 90, y: 44, w: 1020, h: 560 }, OX = WINR.x, OY = WINR.y + 37, CHH = WINR.h - 37;
  const TW = 180, TH = 111, CXS = 194, RYS = 125, GXO = OX + 20, GYO = OY + 62, SECS = ['今日', '昨日'];
  const ART = {
    land1: [340, 210, c => landscape(c, 0, 0, 340, 210, 1)], land2: [340, 210, c => landscape(c, 0, 0, 340, 210, 2)], land3: [340, 210, c => landscape(c, 0, 0, 340, 210, 4)],
    chart: [440, 272, c => { c.fillStyle = C.win; c.fillRect(0, 0, 440, 272); chartContent(c, 0, 0, 440, 272); }],
    doc: [500, 309, c => { c.fillStyle = C.win; c.fillRect(0, 0, 500, 309); docContent(c, 0, 0, 500, 309); }],
  };
  /* 「請求」の 2 文字に黄色い下線（画像の中の文字を探したことを見せる） */
  function hlText(ctx, x, y, size, weight, hl) {
    if (hl <= 0) return;
    const w = textW(ctx, '請求', size, weight);
    fillRR(ctx, x - 2, y - size * .62, w + 4, size * 1.24, 4, `rgba(255,201,77,${.22 * hl})`);
    ctx.save(); ctx.shadowColor = C.yellow; ctx.shadowBlur = 8 * ctx.getTransform().a * hl; fillRR(ctx, x, y + size * .56, w * hl, 3, 1.5, C.yellow); ctx.restore();
  }
  function invoice(ctx, v, hl) {
    ctx.fillStyle = C.winTop; ctx.fillRect(0, 0, 340, 210);
    text(ctx, '請求書', 24, 38, { size: 26, weight: 700 }); hlText(ctx, 24, 38, 26, 700, hl);
    fillRR(ctx, 270, 22, 46, 32, 8, C.accent);
    lines(ctx, 24, 66, 190, 1, { col: C.bar3, h: 5 });
    text(ctx, '請求金額', 24, 104, { size: 15, weight: 600, color: C.sub }); hlText(ctx, 24, 104, 15, 600, hl);
    text(ctx, v, 316, 104, { size: 19, weight: 700, align: 'right' });
    ctx.fillStyle = C.winLine; ctx.fillRect(24, 122, 292, 1);
    text(ctx, '支払期限', 24, 144, { size: 15, weight: 600, color: C.sub }); text(ctx, '12/10', 316, 144, { size: 15, weight: 600, align: 'right' });
    lines(ctx, 24, 176, 292, 2, { gap: 14, h: 6, col: C.bar2, seed: 8 });
  }
  function drawArt(ctx, it, x, y, w, h, hl = 0) {
    ctx.save(); rr(ctx, x, y, w, h, 8); ctx.clip(); ctx.translate(x, y);
    if (it.k === 'inv') { ctx.scale(w / 340, h / 210); invoice(ctx, it.v, hl); }
    else { const [dw, dh, fn] = ART[it.k]; ctx.scale(w / dw, h / dh); fn(ctx); }
    ctx.restore();
  }
  function layout(ids) {
    const pos = {}, hdr = {}; let y = 0;
    SECS.forEach((name, si) => {
      const m = ITEMS.map((_, i) => i).filter(i => ids.includes(i) && ITEMS[i].s === si); if (!m.length) return;
      hdr[name] = y; y += 30; m.forEach((id, i) => { pos[id] = { x: (i % 3) * CXS, y: y + Math.floor(i / 3) * RYS }; }); y += Math.ceil(m.length / 3) * RYS;
    });
    return { pos, hdr };
  }
  /* states = [{t0, ids}]。状態が変わると、残るものは詰まり、消えるものは縮み、戻るものは膨らむ */
  function frame(states, t) {
    let k = 0; states.forEach((s, i) => { if (t >= s.t0) k = i; });
    const cur = layout(states[k].ids), prev = k ? layout(states[k - 1].ids) : cur, e = k ? E.outCubic(P(t, states[k].t0, states[k].t0 + .4)) : 1;
    const pi = k ? states[k - 1].ids : states[k].ids, ci = states[k].ids, tiles = [];
    ITEMS.forEach((_, id) => {
      const a = pi.includes(id), b = ci.includes(id);
      if (a && b) tiles.push({ id, x: lerp(prev.pos[id].x, cur.pos[id].x, e), y: lerp(prev.pos[id].y, cur.pos[id].y, e), a: 1, s: 1 });
      else if (b) tiles.push({ id, ...cur.pos[id], a: e, s: lerp(.6, 1, e) });
      else if (a) tiles.push({ id, ...prev.pos[id], a: 1 - e, s: lerp(1, .6, e) });
    });
    const hdrs = SECS.map(name => { const a = name in prev.hdr, b = name in cur.hdr; return a && b ? { name, y: lerp(prev.hdr[name], cur.hdr[name], e), a: 1 } : b ? { name, y: cur.hdr[name], a: e } : a ? { name, y: prev.hdr[name], a: 1 - e } : null; }).filter(Boolean);
    return { tiles: tiles.filter(x => x.a > .01), hdrs };
  }
  const CHIPS = [{ l: '範囲', g: 'dashed' }, { l: 'ウィンドウ', g: 'window' }, { l: '全画面', g: 'display' }, { l: '取り込み', g: 'save' }, { l: 'お気に入り', g: 'star' }];
  function chipRects() {
    let x = OX + 340; return CHIPS.map(c => { const w = textW(octx, c.l, 12.5, 600) + 44, r = { x, y: OY + 11, w, h: 30 }; x += w + 8; return { ...c, r }; });
  }
  /* o: { t, states, sel, star(id)→0..1, query, focus, hl, chipOn, alpha, scale } */
  function history(ctx, o) {
    if (o.alpha <= 0) return;
    appWindow(ctx, { ...WINR, title: '履歴', alpha: o.alpha, scale: o.scale, content: (c) => {
      // 上の帯：検索欄と絞り込み
      c.fillStyle = C.winTop; c.fillRect(OX, OY, WINR.w, 52); c.fillStyle = C.winLine; c.fillRect(OX, OY + 52, WINR.w, 1);
      fillRR(c, OX + 20, OY + 10, 300, 32, 9, C.bar);
      if (o.focus > 0) withAlpha(c, o.focus, () => { c.strokeStyle = C.accent; c.lineWidth = 2; rr(c, OX + 21, OY + 11, 298, 30, 8); c.stroke(); });
      glyph(c, 'search', OX + 40, OY + 26, 14, C.sub, 1.6);
      if (o.query) {
        text(c, o.query, OX + 58, OY + 26.5, { size: 14, weight: 500 });
        if (o.focus > 0 && Math.floor(o.t * 2) % 2 === 0) { c.fillStyle = C.accent; c.fillRect(OX + 58 + textW(c, o.query, 14, 500) + 2, OY + 17, 2, 18); }
        fillRR(c, OX + 292, OY + 17, 18, 18, 9, C.bar3); glyph(c, 'close', OX + 301, OY + 26, 9, C.text, 1.6);
      } else {
        if (o.focus > 0 && Math.floor(o.t * 2) % 2 === 0) { c.fillStyle = C.accent; c.fillRect(OX + 58, OY + 17, 2, 18); }
        else text(c, '検索', OX + 58, OY + 26.5, { size: 14, weight: 500, color: C.faint });
      }
      chipRects().forEach(ch => {
        const on = ch.l === 'お気に入り' ? o.chipOn : 0;
        fillRR(c, ch.r.x, ch.r.y, ch.r.w, ch.r.h, 15, C.bar); if (on > 0) withAlpha(c, on, () => fillRR(c, ch.r.x, ch.r.y, ch.r.w, ch.r.h, 15, C.accent));
        glyph(c, ch.g, ch.r.x + 18, ch.r.y + 15, 12, C.text, 1.5); text(c, ch.l, ch.r.x + 31, ch.r.y + 15.5, { size: 12.5, weight: 600 });
      });
      c.fillStyle = C.winLine; c.fillRect(OX + 640, OY + 53, 1, CHH - 53);
      // 左：日付ごとの格子
      const f = frame(o.states, o.t); c.save(); c.beginPath(); c.rect(OX, OY + 53, 640, CHH - 53); c.clip();
      f.hdrs.forEach(h => withAlpha(c, h.a, () => text(c, h.name, GXO + 2, GYO + h.y + 12, { size: 13, weight: 700, color: C.sub })));
      f.tiles.forEach(tl => {
        const x = GXO + tl.x, y = GYO + tl.y;
        withAlpha(c, tl.a, () => {
          c.save(); c.translate(x + TW / 2, y + TH / 2); c.scale(tl.s, tl.s); c.translate(-x - TW / 2, -y - TH / 2);
          drawArt(c, ITEMS[tl.id], x, y, TW, TH);
          c.strokeStyle = 'rgba(255,255,255,.1)'; c.lineWidth = 1; rr(c, x + .5, y + .5, TW - 1, TH - 1, 8); c.stroke();
          if (tl.id === o.sel) { c.strokeStyle = C.accent; c.lineWidth = 3; rr(c, x - 3, y - 3, TW + 6, TH + 6, 11); c.stroke(); }
          const st = o.star(tl.id); if (st > 0) { c.save(); c.translate(x + TW - 18, y + 18); c.scale(lerp(.5, 1, spring(st, 1.2, 9)), lerp(.5, 1, spring(st, 1.2, 9))); fillRR(c, -13, -13, 26, 26, 13, 'rgba(10,12,20,.72)'); glyph(c, 'starFill', 0, 0, 14, C.yellow); c.restore(); }
          c.restore();
        });
      });
      c.restore();
      // 右：選んだ件の詳細
      if (o.sel !== null) {
        const dx = OX + 660; shadow(c, 18, 6, .4); fillRR(c, dx, OY + 72, 340, 210, 8, '#000'); noShadow(c);
        drawArt(c, ITEMS[o.sel], dx, OY + 72, 340, 210, o.hl); c.strokeStyle = 'rgba(255,255,255,.1)'; c.lineWidth = 1; rr(c, dx + .5, OY + 72.5, 339, 209, 8); c.stroke();
        fillRR(c, dx, OY + 302, 340, 34, 8, C.winTop); c.strokeStyle = C.winLine; rr(c, dx + .5, OY + 302.5, 339, 33, 8); c.stroke();
        lines(c, dx + 14, OY + 316, 150, 1, { h: 6, col: C.bar3 });
        const st = o.star(o.sel); glyph(c, st > 0 ? 'starFill' : 'star', dx + 320, OY + 319, 15, st > 0 ? C.yellow : C.faint, 1.5);
        [[64, C.accent], [54, C.teal], [72, C.pink]].reduce((px, [w, col]) => { fillRR(c, px, OY + 354, w, 24, 12, C.bar); c.fillStyle = col; c.beginPath(); c.arc(px + 13, OY + 366, 4, 0, TAU); c.fill(); fillRR(c, px + 24, OY + 363, w - 34, 6, 3, C.bar3); return px + w + 8; }, dx);
        lines(c, dx, OY + 404, 340, 3, { col: C.bar2, gap: 16, h: 6, seed: 4 });
      }
    } });
  }

  CLIP({
    dur: 7.0,
    world(ctx, t) {
      desktop(ctx);
      const sel = t < 1.15 ? 0 : t < 3.5 ? 1 : t < 4.7 ? 4 : t < 5.55 ? 1 : 0;
      const query = t < 1.1 ? '' : t < 1.5 ? '請' : t < 5.5 ? '請求' : '';
      const focus = E.outCubic(P(t, .6, .75)) * (1 - E.outCubic(P(t, 5.6, 5.8)));
      const hl = E.outCubic(P(t, 1.6, 2.1)) * (1 - E.outCubic(P(t, 5.5, 5.65)));
      const chipOn = Math.max(0, E.outCubic(P(t, 3.4, 3.55)) - E.outCubic(P(t, 4.6, 4.75)));
      history(ctx, { t, states: STATES, sel, star: id => id === 4 || id === 5 ? 1 : 0, query, focus, hl, chipOn, alpha: 1, scale: 1 });
      const fav = chipRects()[4].r, FAV = [fav.x + fav.w / 2, fav.y + fav.h / 2], FIELD = [OX + 170, OY + 26], CLR = [OX + 301, OY + 26];
      const [cx, cy] = track(t, [[0, ...HOME], [.2, ...HOME], K([.55, ...FIELD], E.inOutCubic), [2.2, ...FIELD], K([3.3, ...FAV], E.inOutCubic), [4.7, ...FAV], K([5.4, ...CLR], E.inOutCubic), [5.9, ...CLR], K([6.7, ...HOME], E.inOutCubic)]);
      ripple(ctx, t, FIELD[0], FIELD[1], .6); ripple(ctx, t, FAV[0], FAV[1], 3.4); ripple(ctx, t, FAV[0], FAV[1], 4.6); ripple(ctx, t, CLR[0], CLR[1], 5.5);
      cursor(ctx, cx, cy, { press: [[.6, .75], [3.4, 3.55], [4.6, 4.75], [5.5, 5.65]].some(([a, b]) => t >= a && t < b) ? 1 : 0 });
    },
  });
})();
