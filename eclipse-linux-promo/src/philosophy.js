/*
 * Eclipse Linux — «Beyond the familiar» · film 2: philosophy & release model (60 s).
 * Deterministic canvas renderer: EclipsePhilosophy.render(ctx, t) draws the frame at time t (seconds).
 * Palette: deep forest green, cream, sage, sand, clay — calm natural tones, no neon.
 * Layout adapts to the canvas aspect: 16:9 (logical 1920×1080) or 9:16 (logical 1080×1920).
 */
(function (root) {
  'use strict';

  const DURATION = 60;
  const FPS = 30;
  const TAU = Math.PI * 2;

  // ── palette ──────────────────────────────────────────────────────────────
  const COL = {
    cream: '#EFE7D6',
    cream2: '#E2D6BC',
    sage: '#A3B8A0',
    sageDim: '#6F8571',
    sand: '#D2BC8E',
    clay: '#C2906F',
    moss: '#2C4A38',
    moon: '#0A1510',
  };
  const BR = { stable: '#9DBA94', testing: '#D3B886', dev: '#C69072' };
  const cr = (a) => `rgba(239,231,214,${a})`;
  const sg = (a) => `rgba(163,184,160,${a})`;
  const sd = (a) => `rgba(210,188,142,${a})`;
  const rgbaHex = (hex, a) => { const n = parseInt(hex.slice(1), 16); return `rgba(${n >> 16},${(n >> 8) & 255},${n & 255},${a})`; };

  const F = {
    disp: (wt, px, it) => `${it ? 'italic ' : ''}${wt} ${px}px "Inter Display", "Inter", sans-serif`,
    ui: (wt, px) => `${wt} ${px}px "Inter", sans-serif`,
    mono: (wt, px) => `${wt} ${px}px "JetBrains Mono", "DejaVu Sans Mono", monospace`,
  };

  // ── math ─────────────────────────────────────────────────────────────────
  const clamp = (x, a = 0, b = 1) => (x < a ? a : x > b ? b : x);
  const lerp = (a, b, t) => a + (b - a) * t;
  const prog = (t, a, b) => clamp((t - a) / (b - a));
  const E = {
    outC: (x) => 1 - Math.pow(1 - x, 3),
    inC: (x) => x * x * x,
    ioC: (x) => (x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2),
    outE: (x) => (x >= 1 ? 1 : 1 - Math.pow(2, -10 * x)),
    ioS: (x) => -(Math.cos(Math.PI * x) - 1) / 2,
    outBack: (x) => { const c1 = 1.2, c3 = c1 + 1; return 1 + c3 * Math.pow(x - 1, 3) + c1 * Math.pow(x - 1, 2); },
  };
  const win = (t, a, b, fin = 0.6, fout = 0.6) => E.ioS(prog(t, a, a + fin)) * (1 - E.ioS(prog(t, b - fout, b)));
  function mulberry32(a) {
    return function () {
      a |= 0; a = (a + 0x6d2b79f5) | 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }
  const hash = (n) => { const x = Math.sin(n * 127.1 + 311.7) * 43758.5453; return x - Math.floor(x); };

  // ── frame state ──────────────────────────────────────────────────────────
  let S = 1, GA = 1, VW = 1920, VH = 1080, PORT = false, CX = 960, CY = 540, FRAME = 0;
  let LOGO = null;
  const al = (ctx, a = 1) => { ctx.globalAlpha = clamp(GA * a); };

  const BUF = {};
  function buffer(key, wpx, hpx) {
    wpx = Math.max(2, Math.ceil(wpx)); hpx = Math.max(2, Math.ceil(hpx));
    let c = BUF[key];
    if (!c || c.width !== wpx || c.height !== hpx) {
      c = document.createElement('canvas'); c.width = wpx; c.height = hpx; BUF[key] = c;
    }
    return c;
  }

  // ── typography ───────────────────────────────────────────────────────────
  function font(ctx, f, tr = 0) { ctx.font = f; ctx.letterSpacing = tr + 'px'; }
  function text(ctx, s, x, y, f, color, a = 1, align = 'left', tr = 0) {
    font(ctx, f, tr);
    ctx.fillStyle = color; ctx.textAlign = align; ctx.textBaseline = 'alphabetic';
    if (align === 'center') x += tr / 2; else if (align === 'right') x += tr;
    al(ctx, a);
    ctx.fillText(s, x, y);
  }
  function tw(ctx, s, f, tr = 0) { font(ctx, f, tr); return ctx.measureText(s).width - (s.length ? tr : 0); }
  function wrap(ctx, s, f, maxW) {
    font(ctx, f, 0);
    const words = s.split(' '), lines = [];
    let cur = '';
    for (const w of words) {
      const test = cur ? cur + ' ' + w : w;
      if (ctx.measureText(test).width > maxW && cur) { lines.push(cur); cur = w; } else cur = test;
    }
    if (cur) lines.push(cur);
    return lines;
  }
  // calm word-by-word reveal
  function reveal(ctx, lines, x, y, t, tIn, tOut, o = {}) {
    const size = o.size || 56, lh = o.lh || size * 1.22, stagger = o.stagger ?? 0.07, dur = o.dur ?? 0.9;
    const f = o.font || F.disp(o.weight || 300, size, o.italic), tr = o.tr ?? -size * 0.01;
    const outP = E.ioS(prog(t, tOut, tOut + (o.outDur || 0.6)));
    if (t < tIn || outP >= 1) return;
    font(ctx, f, tr);
    const space = ctx.measureText(' ').width;
    let wi = 0;
    for (let li = 0; li < lines.length; li++) {
      const words = lines[li].split(' ');
      const widths = words.map((wd) => ctx.measureText(wd).width);
      const total = widths.reduce((s, v) => s + v, 0) + space * (words.length - 1);
      let cx = o.align === 'center' ? x - total / 2 : x;
      const ly = y + li * lh;
      for (let k = 0; k < words.length; k++) {
        const t0 = tIn + wi * stagger; wi++;
        const p = E.ioS(prog(t, t0, t0 + dur));
        font(ctx, f, tr);
        ctx.fillStyle = o.color || COL.cream; ctx.textAlign = 'left'; ctx.textBaseline = 'alphabetic';
        al(ctx, p * (1 - outP));
        ctx.fillText(words[k], cx, ly + (1 - E.outC(p)) * size * 0.28 - outP * size * 0.18);
        cx += widths[k] + space;
      }
    }
  }
  function label(ctx, s, x, y, a, color = COL.sage, align = 'left') {
    text(ctx, s, x, y, F.mono(500, 14), color, a, align, 4.5);
  }

  // ── background ───────────────────────────────────────────────────────────
  function background(ctx, t) {
    const g = ctx.createRadialGradient(CX, CY * 0.92, 0, CX, CY, Math.hypot(VW, VH) * 0.62);
    g.addColorStop(0, '#132A1F'); g.addColorStop(0.5, '#0D1D15'); g.addColorStop(1, '#07100B');
    ctx.globalAlpha = 1; ctx.fillStyle = g; ctx.fillRect(0, 0, VW, VH);
    // slow drifting mist
    for (let i = 0; i < 5; i++) {
      const x = VW * (0.15 + 0.7 * hash(i * 3.1)) + Math.sin(t * 0.045 + i * 1.7) * VW * 0.09;
      const y = VH * (0.2 + 0.6 * hash(i * 7.3)) + Math.cos(t * 0.037 + i) * VH * 0.07;
      const R = Math.max(VW, VH) * (0.28 + 0.16 * hash(i * 1.9));
      const fg = ctx.createRadialGradient(x, y, 0, x, y, R);
      fg.addColorStop(0, i % 2 ? 'rgba(120,150,112,0.055)' : 'rgba(215,195,150,0.028)'); fg.addColorStop(1, 'rgba(0,0,0,0)');
      ctx.fillStyle = fg; ctx.fillRect(x - R, y - R, 2 * R, 2 * R);
    }
  }
  // dust motes in warm light
  function motes(ctx, t, n, a) {
    if (a <= 0) return;
    const r = mulberry32(77);
    for (let i = 0; i < n; i++) {
      const bx = r() * VW, by = r() * VH, sp = 4 + r() * 10, ph = r() * TAU, sz = 0.6 + r() * 1.6, depth = r();
      const x = bx + Math.sin(t * 0.17 + ph) * 26 * (0.5 + depth);
      const y = ((by - t * sp * (0.4 + depth) + VH * 10) % (VH + 40)) - 20;
      al(ctx, a * (0.08 + 0.3 * depth) * (0.6 + 0.4 * Math.sin(t * 0.9 + ph * 2)));
      ctx.fillStyle = COL.cream;
      ctx.beginPath(); ctx.arc(x, y, sz * (0.6 + depth), 0, TAU); ctx.fill();
    }
    // a few large soft bokeh
    for (let i = 0; i < 6; i++) {
      const x = VW * hash(i * 9.7 + 1) + Math.sin(t * 0.06 + i) * 40, y = VH * hash(i * 4.3 + 2) + Math.cos(t * 0.05 + i) * 30;
      const R = 40 + 70 * hash(i * 2.2);
      const g = ctx.createRadialGradient(x, y, 0, x, y, R);
      g.addColorStop(0, cr(0.035)); g.addColorStop(1, cr(0));
      al(ctx, a); ctx.fillStyle = g; ctx.beginPath(); ctx.arc(x, y, R, 0, TAU); ctx.fill();
    }
  }

  // ── the Eclipse mark (placeholder: cream crescent; replaced by official logo if supplied) ──
  function markCore(r, sun, moonD, ps) {
    const half = r * (2.0 + Math.min(moonD, 2.8));
    const c = buffer('core', half * 2 * ps, half * 2 * ps);
    const x = c.getContext('2d');
    x.setTransform(1, 0, 0, 1, 0, 0); x.globalAlpha = 1; x.shadowBlur = 0; x.clearRect(0, 0, c.width, c.height);
    x.setTransform(ps, 0, 0, ps, 0, 0);
    const cx = half, cy = half;
    if (sun > 0) {
      x.globalAlpha = sun;
      const lg = x.createLinearGradient(cx - r, cy + r, cx + r, cy - r);
      lg.addColorStop(0, '#F6F0E2'); lg.addColorStop(0.5, COL.cream2); lg.addColorStop(1, COL.sand);
      x.fillStyle = lg;
      x.shadowColor = 'rgba(220,200,160,0.55)'; x.shadowBlur = r * 0.38 * ps;
      x.beginPath(); x.arc(cx, cy, r, 0, TAU); x.fill();
      x.shadowBlur = 0;
      x.globalAlpha = 1;
    }
    const ang = -Math.PI / 4, mx = cx + Math.cos(ang) * moonD * r, my = cy + Math.sin(ang) * moonD * r, mr = r * 0.962;
    const mg = x.createRadialGradient(mx + mr * 0.3, my - mr * 0.3, mr * 0.1, mx, my, mr);
    mg.addColorStop(0, '#11231A'); mg.addColorStop(1, '#09140F');
    x.fillStyle = mg; x.beginPath(); x.arc(mx, my, mr, 0, TAU); x.fill();
    return { img: c, half };
  }
  // st: {draw, sun, moon, glow, rays, alpha}
  function drawMark(ctx, x, y, r, st) {
    const a = st.alpha ?? 1;
    if (a <= 0.002 || r < 0.5) return;
    const m = ctx.getTransform(), ps = Math.hypot(m.a, m.b);
    const glow = st.glow ?? 1, sun = st.sun ?? 1, moon = st.moon ?? 0.115, logo = LOGO ? (st.logo ?? 0) : 0;
    ctx.save();
    if (glow > 0 && sun > 0) {
      const R = r * (2.3 + 0.6 * glow);
      const g = ctx.createRadialGradient(x, y, r * 0.95, x, y, R);
      g.addColorStop(0, sd(0.2 * glow * sun)); g.addColorStop(0.2, sd(0.07 * glow * sun)); g.addColorStop(0.55, sd(0.02 * glow * sun)); g.addColorStop(1, sd(0));
      al(ctx, a); ctx.fillStyle = g; ctx.beginPath(); ctx.arc(x, y, R, 0, TAU); ctx.fill();
    }
    const rays = st.rays || 0;
    if (rays > 0 && sun > 0) {
      ctx.strokeStyle = COL.sand; ctx.lineCap = 'round';
      const N = 96;
      for (let i = 0; i < N; i++) {
        const an = (i / N) * TAU + (st.rot || 0);
        const len = r * (0.15 + 0.55 * Math.pow(hash(i * 3.7), 2) + 0.25 * hash(i * 1.3)) * rays;
        ctx.lineWidth = 0.8;
        al(ctx, a * 0.06 * rays * sun * (0.4 + hash(i * 5.1)));
        ctx.beginPath(); ctx.moveTo(x + Math.cos(an) * r * 1.04, y + Math.sin(an) * r * 1.04);
        ctx.lineTo(x + Math.cos(an) * (r * 1.04 + len), y + Math.sin(an) * (r * 1.04 + len)); ctx.stroke();
      }
    }
    const draw = st.draw ?? 1;
    const outlineA = (1 - sun) * (draw > 0 ? 1 : 0);
    if (outlineA > 0.002) {
      const a0 = -Math.PI / 2, a1 = a0 + TAU * draw;
      ctx.lineCap = 'round';
      for (const [lw, aa] of [[9, 0.05], [3.5, 0.14], [1.4, 0.9]]) {
        ctx.lineWidth = lw; ctx.strokeStyle = COL.cream;
        al(ctx, a * aa * outlineA); ctx.beginPath(); ctx.arc(x, y, r, a0, a1); ctx.stroke();
      }
      if (draw < 1) {
        const hx = x + Math.cos(a1) * r, hy = y + Math.sin(a1) * r;
        const hg = ctx.createRadialGradient(hx, hy, 0, hx, hy, 16);
        hg.addColorStop(0, cr(0.7)); hg.addColorStop(1, cr(0));
        al(ctx, a * outlineA); ctx.fillStyle = hg; ctx.beginPath(); ctx.arc(hx, hy, 16, 0, TAU); ctx.fill();
      }
    }
    if (sun > 0 && logo < 1) {
      const core = markCore(r, sun, moon, ps);
      al(ctx, a * (1 - logo));
      ctx.drawImage(core.img, x - core.half, y - core.half, core.half * 2, core.half * 2);
    }
    if (logo > 0) {
      const iw = LOGO.width || LOGO.naturalWidth, ih = LOGO.height || LOGO.naturalHeight;
      const box = r * 2.3, sc = Math.min(box / iw, box / ih);
      al(ctx, a * logo);
      ctx.drawImage(LOGO, x - (iw * sc) / 2, y - (ih * sc) / 2, iw * sc, ih * sc);
    }
    ctx.restore();
  }

  // persistent mark: one actor that travels through the film
  function markKeys() {
    if (!PORT) return [
      [0, CX, CY, 118], [6.3, CX, CY, 118], [7.4, CX, CY - 200, 60],
      [11.2, CX, CY - 200, 60], [12.3, CX, CY - 135, 92],
      [17.0, CX, CY - 135, 92], [18.1, 150, 112, 12],
      [47.0, 150, 112, 12], [48.3, 1370, 318, 40],
      [52.2, 1370, 318, 40], [53.8, CX, CY - 150, 100],
    ];
    return [
      [0, CX, CY, 130], [6.3, CX, CY, 130], [7.4, CX, CY - 360, 70],
      [11.2, CX, CY - 360, 70], [12.3, CX, CY - 300, 104],
      [17.0, CX, CY - 300, 104], [18.1, 96, 120, 12],
      [47.0, 96, 120, 12], [48.3, CX, 470, 44],
      [52.2, CX, 470, 44], [53.8, CX, CY - 330, 118],
    ];
  }
  function markAt(t) {
    const K = markKeys();
    if (t <= K[0][0]) return K[0].slice(1);
    for (let i = 0; i < K.length - 1; i++) {
      const [t0, x0, y0, r0] = K[i], [t1, x1, y1, r1] = K[i + 1];
      if (t >= t0 && t < t1) {
        const p = E.ioC(prog(t, t0, t1));
        return [lerp(x0, x1, p), lerp(y0, y1, p), r0 * Math.pow(r1 / r0, p)];
      }
    }
    return K[K.length - 1].slice(1);
  }
  function drawPersistentMark(ctx, t) {
    const [x, y, r] = markAt(t);
    const breathe = 0.9 + 0.1 * Math.sin(t * 0.9);
    const finalBoost = 0.5 * Math.exp(-Math.pow((t - 53.6) / 0.9, 2));
    drawMark(ctx, x, y, r, {
      draw: E.ioC(prog(t, 0.5, 2.3)),
      sun: E.ioS(prog(t, 1.7, 2.9)),
      moon: lerp(2.6, 0.115, E.ioC(prog(t, 2.3, 4.7))),
      glow: E.ioS(prog(t, 3.4, 5.4)) * breathe + finalBoost,
      rays: 0.6 * E.ioS(prog(t, 3.8, 5.6)) * (r > 30 ? 1 : 0) + finalBoost * 0.8,
      rot: t * 0.012,
      logo: E.ioS(prog(t, 4.8, 5.8)),
    });
    // small brand line next to the corner anchor
    const anchorA = win(t, 18.0, 47.1, 0.6, 0.5);
    if (anchorA > 0) text(ctx, 'ECLIPSE LINUX', x + 26, y + 5, F.mono(500, 13), COL.cream, anchorA * 0.8, 'left', 4.5);
  }

  // ── scene 2: the quote ───────────────────────────────────────────────────
  function sceneQuote(ctx, t) {
    const lines = PORT ? ['Linux — это больше,', 'чем просто', 'операционная система'] : ['Linux — это больше,', 'чем просто операционная система'];
    const size = PORT ? 70 : 64;
    reveal(ctx, lines, CX, PORT ? CY - 60 : CY + 10, t, 6.9, 10.75, { size, align: 'center', stagger: 0.12, dur: 1.1, weight: 300, lh: size * 1.2 });
  }

  // ── scene 3: name + slogan ───────────────────────────────────────────────
  function sceneTitle(ctx, t) {
    const out = 1 - E.ioS(prog(t, 16.6, 17.3));
    if (out <= 0) return;
    const p = E.outE(prog(t, 12.2, 14.2));
    const size = PORT ? 108 : 92;
    const tr = lerp(size * 0.5, size * 0.2, p);
    const save = GA; GA = out;
    if (!PORT) {
      const f1 = F.disp(500, size), f2 = F.disp(200, size);
      const w1 = tw(ctx, 'ECLIPSE', f1, tr), w2 = tw(ctx, 'LINUX', f2, tr), gap = size * 0.34 + tr;
      const sx = CX - (w1 + gap + w2) / 2, y = CY + 70;
      text(ctx, 'ECLIPSE', sx, y, f1, COL.cream, p, 'left', tr);
      text(ctx, 'LINUX', sx + w1 + gap, y, f2, COL.cream, p, 'left', tr);
    } else {
      text(ctx, 'ECLIPSE', CX, CY - 40, F.disp(500, size), COL.cream, p, 'center', tr);
      text(ctx, 'LINUX', CX, CY + 80, F.disp(200, size), COL.cream, p, 'center', tr);
    }
    GA = save;
    reveal(ctx, ['Beyond the familiar.'], CX, PORT ? CY + 190 : CY + 150, t, 13.6, 16.6, { size: PORT ? 44 : 38, italic: true, weight: 300, align: 'center', color: COL.sand, stagger: 0.14, dur: 1.2, tr: 1 });
  }

  // ── scene 4: philosophy ──────────────────────────────────────────────────
  const PRINCIPLES = [
    { en: 'Stability first', ru: 'Стабильность важнее погони за самыми новыми версиями.', art: artCairn },
    { en: 'Independence', ru: 'Собственная основа и самостоятельное развитие.', art: artTree },
    { en: 'Lightweight', ru: 'Разумное использование ресурсов без ненужного утяжеления.', art: artLeaf },
    { en: 'Consistency', ru: 'Продуманные обновления и совместимость компонентов.', art: artRings },
    { en: 'Identity', ru: 'Собственный характер, дизайн и экосистема.', art: artIdentity },
  ];
  const P0 = 17.5, PD = 3.75;
  function scenePhilosophy(ctx, t) {
    const A = win(t, 17.6, 36.3, 0.6, 0.6);
    if (A <= 0) return;
    GA = A;
    const L = PORT
      ? { tx: 90, lab: 1120, title: 1222, desc: 1290, dw: 900, ts: 86, ds: 33, ix: CX, iy: 730, prog: 1500 }
      : { tx: 180, lab: 405, title: 505, desc: 568, dw: 640, ts: 88, ds: 30, ix: 1370, iy: 540, prog: 760 };
    label(ctx, 'ФИЛОСОФИЯ ПРОЕКТА', L.tx, L.lab, E.ioS(prog(t, 17.9, 18.7)));
    for (let i = 0; i < PRINCIPLES.length; i++) {
      const a = P0 + i * PD, b = a + PD;
      if (t < a - 0.1 || t > b + 0.4) continue;
      const pr = PRINCIPLES[i];
      const last = i === PRINCIPLES.length - 1;
      const tOut = b - 0.5 + (last ? 0.2 : 0);
      text(ctx, `0${i + 1} / 05`, L.tx + tw(ctx, 'ФИЛОСОФИЯ ПРОЕКТА', F.mono(500, 14), 4.5) + 28, L.lab, F.mono(500, 14), COL.sand,
        win(t, a + 0.05, tOut + 0.5, 0.4, 0.4), 'left', 3);
      reveal(ctx, [pr.en], L.tx - 4, L.title, t, a + 0.25, tOut, { size: L.ts, weight: 300, stagger: 0.1, dur: 0.9 });
      const dl = wrap(ctx, pr.ru, F.ui(400, L.ds), L.dw);
      reveal(ctx, dl, L.tx, L.desc + L.ds * 0.6, t, a + 0.6, tOut, { font: F.ui(400, L.ds), size: L.ds, lh: L.ds * 1.45, color: COL.sage, stagger: 0.035, dur: 0.8, tr: 0 });
      // illustration
      const ia = win(t, a + 0.05, b + (last ? 0.1 : 0.25), 0.5, 0.55);
      if (ia > 0) {
        const keep = GA; GA = A * ia;
        ctx.save();
        frameCircle(ctx, L.ix, L.iy, t - a);
        pr.art(ctx, L.ix, L.iy, t - a, t);
        ctx.restore();
        GA = keep;
      }
    }
    // progress
    for (let i = 0; i < 5; i++) {
      const active = t >= P0 + i * PD && t < P0 + (i + 1) * PD;
      const done = t >= P0 + (i + 1) * PD;
      const x = L.tx + i * 52;
      al(ctx, E.ioS(prog(t, 18.0 + i * 0.08, 18.8 + i * 0.08)) * (active ? 1 : done ? 0.55 : 0.22));
      ctx.fillStyle = active ? COL.cream : COL.sage;
      const fill = active ? E.ioS(prog(t, P0 + i * PD, P0 + (i + 1) * PD)) : 1;
      ctx.fillRect(x, L.prog, 40, 1.5);
      if (active) { al(ctx, 1); ctx.fillStyle = COL.sand; ctx.fillRect(x, L.prog - 0.5, 40 * fill, 2.5); }
    }
  }
  function frameCircle(ctx, x, y, lt) {
    const p = E.ioC(prog(lt, 0, 1.2));
    al(ctx, 0.16); ctx.strokeStyle = COL.sage; ctx.lineWidth = 1;
    ctx.beginPath(); ctx.arc(x, y, 232, -Math.PI / 2, -Math.PI / 2 + TAU * p); ctx.stroke();
  }
  function artCairn(ctx, x, y, lt) {
    const hy = y + 120;
    const hp = E.ioC(prog(lt, 0.15, 1.0));
    al(ctx, 0.7); ctx.strokeStyle = COL.sage; ctx.lineWidth = 1.2;
    ctx.beginPath(); ctx.moveTo(x - 200 * hp, hy); ctx.lineTo(x + 200 * hp, hy); ctx.stroke();
    for (let k = 0; k < 3; k++) {
      al(ctx, 0.22 * hp); ctx.beginPath(); ctx.moveTo(x - 90 + k * 50 - 20, hy + 18 + k * 12); ctx.lineTo(x - 90 + k * 50 + 30, hy + 18 + k * 12); ctx.stroke();
    }
    const stones = [[190, 74, -0.04, 0], [150, 62, 0.05, 10], [112, 52, -0.06, -8], [76, 40, 0.04, 5]];
    let base = hy;
    stones.forEach(([w, h, rot, dx], i) => {
      const cy0 = base - h / 2 + 3;
      base = cy0 - h / 2 + 5;
      const p = prog(lt, 0.5 + i * 0.4, 1.25 + i * 0.4);
      if (p <= 0) return;
      const e = E.outBack(p);
      const yy = cy0 - (1 - e) * 80;
      ctx.save();
      ctx.translate(x + dx, yy); ctx.rotate(rot * (1 + (1 - p) * 3));
      al(ctx, Math.min(1, p * 2));
      ctx.fillStyle = '#16291F'; ctx.beginPath(); ctx.ellipse(0, 0, w / 2, h / 2, 0, 0, TAU); ctx.fill();
      ctx.strokeStyle = COL.cream; ctx.lineWidth = 1.4; ctx.stroke();
      al(ctx, Math.min(1, p * 2) * 0.3); ctx.strokeStyle = COL.cream2; ctx.lineWidth = 1;
      ctx.beginPath(); ctx.ellipse(-w * 0.08, -h * 0.12, w * 0.34, h * 0.26, 0, Math.PI * 1.1, Math.PI * 1.6); ctx.stroke();
      ctx.restore();
    });
    // contact shadow
    const sp = E.ioS(prog(lt, 0.9, 1.6));
    const sg2 = ctx.createRadialGradient(x, hy, 0, x, hy, 110);
    sg2.addColorStop(0, 'rgba(0,0,0,0.35)'); sg2.addColorStop(1, 'rgba(0,0,0,0)');
    al(ctx, sp); ctx.fillStyle = sg2; ctx.beginPath(); ctx.ellipse(x, hy + 2, 110, 10, 0, 0, TAU); ctx.fill();
  }
  let TREE = null;
  function buildTree() {
    const segs = [];
    const r = mulberry32(19);
    (function br(x, y, ang, len, d) {
      const x2 = x + Math.cos(ang) * len, y2 = y + Math.sin(ang) * len;
      segs.push({ x, y, ang, len, d });
      if (d >= 6) return;
      const spread = 0.36 + r() * 0.16, skew = (r() - 0.5) * 0.18;
      br(x2, y2, ang - spread + skew, len * (0.7 + r() * 0.08), d + 1);
      br(x2, y2, ang + spread + skew, len * (0.68 + r() * 0.08), d + 1);
      if (d === 1 || (d === 3 && r() > 0.5)) br(x2, y2, ang + skew * 2, len * 0.6, d + 1);
    })(0, 0, -Math.PI / 2, 78, 0);
    return segs;
  }
  function artTree(ctx, x, y, lt, t) {
    if (!TREE) TREE = buildTree();
    const gy = y + 130;
    const gp = E.ioC(prog(lt, 0.1, 0.8));
    al(ctx, 0.7); ctx.strokeStyle = COL.sage; ctx.lineWidth = 1.2;
    ctx.beginPath(); ctx.moveTo(x - 190 * gp, gy); ctx.lineTo(x + 190 * gp, gy); ctx.stroke();
    // roots
    const rp = E.ioS(prog(lt, 0.3, 1.4));
    ctx.lineCap = 'round';
    for (let k = 0; k < 6; k++) {
      const s = k / 5 - 0.5, L = 50 + 50 * hash(k * 3.3);
      al(ctx, 0.5); ctx.strokeStyle = COL.sage; ctx.lineWidth = 1.2;
      ctx.beginPath(); ctx.moveTo(x, gy);
      const ex = x + s * 150 * rp, ey = gy + L * rp;
      ctx.quadraticCurveTo(x + s * 30, gy + L * 0.6 * rp, ex, ey); ctx.stroke();
    }
    // trunk & branches
    const g = prog(lt, 0.55, 2.6);
    const pts = {};
    const sway = Math.sin(t * 0.8) * 0.012;
    // recompute positions with sway, in order (parents before children)
    const ends = [];
    const stack = [];
    let idx = 0;
    for (const s of TREE) {
      // find parent end by depth stack
      stack.length = s.d;
      const parent = s.d === 0 ? [x, gy] : stack[s.d - 1];
      const ang = s.ang + sway * s.d;
      const sx = parent[0], sy = parent[1];
      const ex = sx + Math.cos(ang) * s.len, ey = sy + Math.sin(ang) * s.len;
      stack[s.d] = [ex, ey];
      const t0 = s.d * 0.13, sp = clamp((g - t0) / 0.2);
      if (sp > 0) {
        al(ctx, 0.88); ctx.strokeStyle = COL.cream; ctx.lineWidth = Math.max(0.7, 2.8 - s.d * 0.36);
        ctx.beginPath(); ctx.moveTo(sx, sy); ctx.lineTo(lerp(sx, ex, sp), lerp(sy, ey, sp)); ctx.stroke();
      }
      if (s.d === 6 && sp >= 1) ends.push([ex, ey, idx]);
      idx++;
    }
    for (const [ex, ey, k] of ends) {
      const lp = E.outBack(prog(lt, 2.3 + hash(k) * 0.5, 2.8 + hash(k) * 0.5));
      if (lp <= 0) continue;
      al(ctx, 0.85); ctx.fillStyle = hash(k * 1.7) > 0.7 ? COL.sand : COL.sage;
      ctx.beginPath(); ctx.arc(ex, ey, 3.2 * lp, 0, TAU); ctx.fill();
    }
  }
  function leafPath(ctx, L, W) {
    ctx.beginPath();
    ctx.moveTo(0, -L / 2);
    ctx.bezierCurveTo(W * 0.75, -L * 0.25, W * 0.55, L * 0.3, 0, L / 2);
    ctx.bezierCurveTo(-W * 0.55, L * 0.3, -W * 0.75, -L * 0.25, 0, -L / 2);
  }
  function artLeaf(ctx, x, y, lt, t) {
    const pos = (u) => [x + Math.sin(u * 1.05) * 72, y - 150 + u * 44, Math.sin(u * 1.05 + 0.7) * 0.5 + 0.35];
    // seeds drifting up
    for (let k = 0; k < 7; k++) {
      const sx = x + (hash(k * 5.1) - 0.5) * 330, sy = y + 160 - ((lt * (12 + 10 * hash(k)) + hash(k * 2.3) * 300) % 330);
      const sa = E.ioS(prog(lt, 0.3 + k * 0.1, 1.2 + k * 0.1)) * 0.45;
      if (Math.hypot(sx - x, sy - y) > 215) continue;
      al(ctx, sa); ctx.strokeStyle = COL.cream2; ctx.lineWidth = 0.8;
      for (let f = 0; f < 5; f++) { const an = -Math.PI / 2 + (f - 2) * 0.32; ctx.beginPath(); ctx.moveTo(sx, sy); ctx.lineTo(sx + Math.cos(an) * 9, sy + Math.sin(an) * 9); ctx.stroke(); }
      ctx.fillStyle = COL.cream2; ctx.beginPath(); ctx.arc(sx, sy + 1, 1.4, 0, TAU); ctx.fill();
    }
    // dotted trail
    for (let k = 1; k <= 14; k++) {
      const u = lt - k * 0.13;
      if (u < 0) break;
      const [px, py] = pos(u);
      al(ctx, 0.35 * (1 - k / 15)); ctx.fillStyle = COL.sage; ctx.beginPath(); ctx.arc(px, py, 1.3, 0, TAU); ctx.fill();
    }
    const [lx, ly, rot] = pos(lt);
    const p = E.ioS(prog(lt, 0.05, 0.7));
    ctx.save(); ctx.translate(lx, ly); ctx.rotate(rot); ctx.scale(1.3, 1.3);
    al(ctx, p); ctx.fillStyle = sg(0.1); leafPath(ctx, 130, 58); ctx.fill();
    ctx.strokeStyle = COL.cream; ctx.lineWidth = 1.4; ctx.stroke();
    ctx.lineWidth = 1; al(ctx, p * 0.75);
    ctx.beginPath(); ctx.moveTo(0, -60); ctx.lineTo(0, 78); ctx.stroke();
    for (let v = 0; v < 5; v++) {
      const vy = -38 + v * 20, vw = 22 - Math.abs(v - 1.5) * 4;
      ctx.beginPath(); ctx.moveTo(0, vy + 10); ctx.quadraticCurveTo(vw * 0.5, vy + 4, vw, vy - 4); ctx.stroke();
      ctx.beginPath(); ctx.moveTo(0, vy + 10); ctx.quadraticCurveTo(-vw * 0.5, vy + 4, -vw, vy - 4); ctx.stroke();
    }
    ctx.restore();
  }
  function artRings(ctx, x, y, lt, t) {
    const rings = [[160, 8, COL.cream, 1.8], [118, 6, COL.sage, 1.8], [76, 4, COL.sand, 1.8]];
    rings.forEach(([R, n, col, lw], ri) => {
      for (let k = 0; k < n; k++) {
        const seed = ri * 10 + k;
        const p = E.ioC(prog(lt, 0.3 + hash(seed) * 0.6, 1.7 + hash(seed) * 0.6));
        const off = (hash(seed * 3.3) - 0.5) * 2.2 * (1 - p);
        const roff = (hash(seed * 7.1) - 0.5) * 36 * (1 - p);
        const spin = t * 0.08 * (ri % 2 ? -1 : 1) * prog(lt, 2.2, 3.0);
        const seg = TAU / n, gap = 0.09;
        const a0 = -Math.PI / 2 + k * seg + gap / 2 + off + spin;
        al(ctx, 0.25 + 0.65 * E.ioS(prog(lt, 0.1, 0.9)));
        ctx.strokeStyle = col; ctx.lineWidth = lw; ctx.lineCap = 'round';
        ctx.beginPath(); ctx.arc(x, y, R + roff, a0, a0 + seg - gap); ctx.stroke();
      }
    });
    // once aligned, a soft light travels the outer ring
    const lp = prog(lt, 2.2, 3.7);
    if (lp > 0 && lp < 1) {
      const an = -Math.PI / 2 + lp * TAU;
      const px = x + Math.cos(an) * 160, py = y + Math.sin(an) * 160;
      const g = ctx.createRadialGradient(px, py, 0, px, py, 22);
      g.addColorStop(0, cr(0.9)); g.addColorStop(1, cr(0));
      al(ctx, Math.sin(lp * Math.PI)); ctx.fillStyle = g; ctx.beginPath(); ctx.arc(px, py, 22, 0, TAU); ctx.fill();
    }
  }
  function artIdentity(ctx, x, y, lt, t) {
    const orbits = [118, 160, 200];
    orbits.forEach((R, k) => {
      const p = E.ioC(prog(lt, 0.2 + k * 0.2, 1.4 + k * 0.2));
      al(ctx, 0.22); ctx.strokeStyle = COL.sage; ctx.lineWidth = 1;
      ctx.beginPath(); ctx.arc(x, y, R, -Math.PI / 2, -Math.PI / 2 + TAU * p); ctx.stroke();
      const an = t * (0.25 - k * 0.06) + k * 2.1;
      al(ctx, p * 0.9); ctx.fillStyle = [COL.cream, COL.sand, COL.sage][k];
      ctx.beginPath(); ctx.arc(x + Math.cos(an) * R, y + Math.sin(an) * R, 4 - k * 0.6, 0, TAU); ctx.fill();
    });
    const mp = E.ioS(prog(lt, 0.4, 1.6));
    drawMark(ctx, x, y, 74, { sun: mp, moon: lerp(1.4, 0.115, E.ioC(prog(lt, 0.6, 2.0))), glow: mp, rays: 0.5 * mp, rot: t * 0.02, logo: mp });
  }

  // ── scene 5: release model ───────────────────────────────────────────────
  const LANES = [
    { name: 'Eclipse Stable', desc: 'Основная стабильная ветка', col: BR.stable, speed: 22, n: 6, size: 6.5, a: 38.1, b: 40.6 },
    { name: 'Eclipse Testing', desc: 'Проверка будущих обновлений и изменений', col: BR.testing, speed: 34, n: 10, size: 5.2, a: 40.6, b: 43.1 },
    { name: 'Eclipse Development', desc: 'Разработка самого дистрибутива', col: BR.dev, speed: 48, n: 15, size: 4.2, a: 43.1, b: 45.6 },
  ];
  function sceneRelease(ctx, t) {
    const A = win(t, 36.3, 47.6, 0.6, 0.6);
    if (A <= 0) return;
    GA = A;
    const L = PORT
      ? { hx: 90, lab: 330, title: 410, ts: 58, ys: [760, 1060, 1360], x0: 90, x1: 990, labAbove: true, flowY: 1600 }
      : { hx: 180, lab: 200, title: 268, ts: 54, ys: [455, 625, 795], x0: 760, x1: 1740, labAbove: false, flowY: 950 };
    label(ctx, 'МОДЕЛЬ ВЫПУСКОВ', L.hx, L.lab, E.ioS(prog(t, 36.5, 37.3)));
    reveal(ctx, PORT ? ['Три направления', 'развития'] : ['Три направления развития'], L.hx - 3, L.title, t, 36.7, 47.0, { size: L.ts, weight: 300, stagger: 0.09 });
    const allOn = prog(t, 45.6, 46.2);
    LANES.forEach((ln, i) => {
      const y = L.ys[i];
      const drawP = E.ioC(prog(t, 37.0 + i * 0.25, 38.4 + i * 0.25));
      if (drawP <= 0) return;
      const active = t >= ln.a && t < ln.b;
      const hi = Math.max(active ? 1 : 0, allOn, t < LANES[0].a ? 0.6 : 0);
      const em = lerp(0.38, 1, E.ioS(clamp(hi)));
      const ly = L.labAbove ? y - 70 : y;
      const lx = L.labAbove ? L.x0 : L.hx;
      // labels
      const la = E.ioS(prog(t, 37.2 + i * 0.25, 38.0 + i * 0.25)) * em;
      al(ctx, la); ctx.fillStyle = ln.col; ctx.beginPath(); ctx.arc(lx + 7, ly - 11, 6, 0, TAU); ctx.fill();
      text(ctx, ln.name, lx + 28, ly, F.disp(400, PORT ? 38 : 38), COL.cream, la, 'left', -0.2);
      text(ctx, ln.desc, lx + 28, ly + 34, F.ui(400, PORT ? 20 : 19), COL.sage, la, 'left', 0.1);
      // lane line
      const x0 = L.x0, x1 = lerp(L.x0, L.x1, drawP);
      const g = ctx.createLinearGradient(L.x0, 0, L.x1, 0);
      g.addColorStop(0, rgbaHex(ln.col, 0)); g.addColorStop(0.12, rgbaHex(ln.col, 0.55)); g.addColorStop(0.88, rgbaHex(ln.col, 0.55)); g.addColorStop(1, rgbaHex(ln.col, 0));
      al(ctx, em); ctx.fillStyle = g; ctx.fillRect(x0, y - 1, x1 - x0, 2);
      // moving updates
      const len = L.x1 - L.x0;
      for (let k = 0; k < ln.n; k++) {
        const ph = hash(i * 31 + k * 7.3) * len;
        const dx = (ph + t * ln.speed * (0.85 + 0.3 * hash(k * 1.1 + i))) % len;
        const px = L.x0 + dx;
        if (px > x1) continue;
        const edge = clamp(dx / 60) * clamp((len - dx) / 60);
        al(ctx, em * edge * 0.95);
        ctx.fillStyle = ln.col;
        ctx.beginPath(); ctx.arc(px, y, ln.size, 0, TAU); ctx.fill();
        if (i === 0) { ctx.strokeStyle = rgbaHex(ln.col, 0.35); ctx.lineWidth = 1; ctx.beginPath(); ctx.arc(px, y, ln.size + 5, 0, TAU); ctx.stroke(); }
      }
      // active lane soft highlight band
      if (hi > 0.01 && t < 45.6 && active) {
        const hb = ctx.createLinearGradient(0, y - 40, 0, y + 40);
        hb.addColorStop(0, rgbaHex(ln.col, 0)); hb.addColorStop(0.5, rgbaHex(ln.col, 0.06)); hb.addColorStop(1, rgbaHex(ln.col, 0));
        al(ctx, E.ioS(prog(t, ln.a, ln.a + 0.5)) * (1 - E.ioS(prog(t, ln.b - 0.4, ln.b)))); ctx.fillStyle = hb; ctx.fillRect(L.x0, y - 40, L.x1 - L.x0, 80);
      }
    });
    // promotions: Development → Testing → Stable
    const flowA = E.ioS(prog(t, 43.6, 44.6)) * (1 - E.ioS(prog(t, 46.9, 47.5)));
    if (flowA > 0) {
      for (let k = 0; k < 16; k++) {
        const from = k % 3 === 2 ? 1 : 2; // most go dev→testing, some testing→stable
        const to = from - 1;
        const t0 = 43.6 + k * 0.28, dur = 1.15;
        const p = (t - t0) / dur;
        if (p <= 0 || p >= 1) continue;
        const sx = lerp(L.x0 + 140, L.x1 - 240, hash(k * 4.7));
        const ex = sx + 120;
        const y0 = L.ys[from], y1 = L.ys[to];
        const e = E.ioS(p);
        const bx = (u) => { const a = 1 - u; return a * a * a * sx + 3 * a * a * u * sx + 3 * a * u * u * ex + u * u * u * ex; };
        const by = (u) => { const a = 1 - u; return a * a * a * y0 + 3 * a * a * u * y0 + 3 * a * u * u * y1 + u * u * u * y1; };
        al(ctx, flowA * 0.25); ctx.strokeStyle = LANES[to].col; ctx.lineWidth = 1;
        ctx.beginPath(); for (let s = 0; s <= 24; s++) { const u = (s / 24) * e; s ? ctx.lineTo(bx(u), by(u)) : ctx.moveTo(bx(u), by(u)); } ctx.stroke();
        al(ctx, flowA * Math.sin(p * Math.PI)); ctx.fillStyle = e < 0.5 ? LANES[from].col : LANES[to].col;
        ctx.beginPath(); ctx.arc(bx(e), by(e), 4.2, 0, TAU); ctx.fill();
      }
      text(ctx, 'DEVELOPMENT  →  TESTING  →  STABLE', PORT ? CX : L.x1, L.flowY, F.mono(500, PORT ? 15 : 15), COL.sage,
        E.ioS(prog(t, 45.7, 46.4)) * (1 - E.ioS(prog(t, 46.9, 47.5))), PORT ? 'center' : 'right', 4);
    }
  }

  // ── scene 6: built from scratch ──────────────────────────────────────────
  const STRATA = [
    { name: 'Linux From Scratch', desc: 'сборка из исходного кода', fill: '#1C3326' },
    { name: 'Собственная основа', desc: 'тулчейн · базовая система', fill: '#264232' },
    { name: 'Eclipse Linux', desc: 'характер · дизайн · экосистема', fill: '#2F5140' },
  ];
  function sceneScratch(ctx, t) {
    const A = win(t, 47.4, 52.7, 0.5, 0.8);
    if (A <= 0) return;
    GA = A;
    const L = PORT
      ? { sx: 110, sw: 860, base: 1010, bh: 110, tx: 90, lab: 1180, title: 1262, ts: 56, note: 1440 }
      : { sx: 1030, sw: 680, base: 820, bh: 120, tx: 180, lab: 430, title: 515, ts: 56, note: 690 };
    for (let i = 0; i < STRATA.length; i++) {
      const s = STRATA[i];
      const p = E.outC(prog(t, 47.7 + i * 0.45, 48.7 + i * 0.45));
      if (p <= 0) continue;
      const y1 = L.base - i * L.bh, y0 = y1 - L.bh;
      const rise = (1 - p) * 30;
      ctx.save();
      al(ctx, p);
      ctx.beginPath();
      ctx.moveTo(L.sx, y1 + rise);
      ctx.lineTo(L.sx, y0 + rise + 8 * Math.sin(i * 2));
      const steps = 24;
      for (let k = 0; k <= steps; k++) {
        const u = k / steps;
        const wy = y0 + rise + Math.sin(u * Math.PI * 2 + i * 1.7 + t * 0.15) * 8 + Math.sin(u * Math.PI * 5 + i) * 3.5;
        ctx.lineTo(L.sx + u * L.sw, wy);
      }
      ctx.lineTo(L.sx + L.sw, y1 + rise);
      ctx.closePath();
      al(ctx, p * 0.85); ctx.fillStyle = s.fill; ctx.fill(); al(ctx, p);
      ctx.strokeStyle = i === 2 ? cr(0.65) : sg(0.35); ctx.lineWidth = 1.2; ctx.stroke();
      ctx.restore();
      text(ctx, s.name, L.sx + 30, y1 - L.bh / 2 + 4 + rise, F.disp(400, PORT ? 28 : 26), COL.cream, p * 0.95);
      text(ctx, s.desc, L.sx + L.sw - 30, y1 - L.bh / 2 + 4 + rise, F.ui(400, PORT ? 17 : 16), COL.sage, p * 0.9, 'right', 0.2);
    }
    label(ctx, 'ОСНОВА', L.tx, L.lab, E.ioS(prog(t, 47.7, 48.4)));
    reveal(ctx, ['Создаётся с нуля', 'на основе Linux From Scratch.'], L.tx - 3, L.title, t, 48.0, 52.0, { size: L.ts, weight: 300, stagger: 0.08 });
    // honest status note
    const na = E.ioS(prog(t, 49.6, 50.4)) * (1 - E.ioS(prog(t, 51.9, 52.5)));
    if (na > 0) {
      const s = 'ПРОЕКТ В АКТИВНОЙ РАЗРАБОТКЕ';
      const w = tw(ctx, s, F.mono(500, 13), 3.5) + 34;
      al(ctx, na); ctx.strokeStyle = COL.sand; ctx.lineWidth = 1; ctx.setLineDash([4, 4]);
      ctx.beginPath(); ctx.roundRect(L.tx, L.note - 22, w, 32, 16); ctx.stroke(); ctx.setLineDash([]);
      text(ctx, s, L.tx + w / 2, L.note - 1, F.mono(500, 13), COL.sand, na, 'center', 3.5);
    }
  }

  // ── scene 7: final card ──────────────────────────────────────────────────
  function sceneFinal(ctx, t) {
    if (t < 52.6) return;
    const L = PORT
      ? { wm: 104, stacked: true, wmY: CY - 70, sl: 44, slY: CY + 150, tg: 25, tgY: CY + 250, tgLines: ['An independent Linux distribution', 'built with purpose.'] }
      : { wm: 88, stacked: false, wmY: CY + 62, sl: 38, slY: CY + 132, tg: 23, tgY: CY + 205, tgLines: ['An independent Linux distribution built with purpose.'] };
    const p = E.outE(prog(t, 53.3, 55.3));
    const tr = lerp(L.wm * 0.5, L.wm * 0.2, p);
    if (!L.stacked) {
      const f1 = F.disp(500, L.wm), f2 = F.disp(200, L.wm);
      const w1 = tw(ctx, 'ECLIPSE', f1, tr), w2 = tw(ctx, 'LINUX', f2, tr), gap = L.wm * 0.34 + tr;
      const sx = CX - (w1 + gap + w2) / 2;
      text(ctx, 'ECLIPSE', sx, L.wmY, f1, COL.cream, p, 'left', tr);
      text(ctx, 'LINUX', sx + w1 + gap, L.wmY, f2, COL.cream, p, 'left', tr);
    } else {
      text(ctx, 'ECLIPSE', CX, L.wmY, F.disp(500, L.wm), COL.cream, p, 'center', tr);
      text(ctx, 'LINUX', CX, L.wmY + L.wm * 1.1, F.disp(200, L.wm), COL.cream, p, 'center', tr);
    }
    reveal(ctx, ['Beyond the familiar.'], CX, L.slY, t, 54.6, 99, { size: L.sl, italic: true, weight: 300, align: 'center', color: COL.sand, stagger: 0.14, dur: 1.2, tr: 1 });
    const la = E.ioS(prog(t, 55.6, 56.6));
    al(ctx, la * 0.5); ctx.fillStyle = COL.sage; ctx.fillRect(CX - 30 * la, L.slY + 30, 60 * la, 1);
    reveal(ctx, L.tgLines, CX, L.tgY, t, 56.0, 99, { font: F.ui(400, L.tg), size: L.tg, lh: L.tg * 1.5, align: 'center', color: COL.cream2, stagger: 0.05, dur: 1.0, tr: 0.6 });
  }

  // ── post ─────────────────────────────────────────────────────────────────
  let NOISE = null;
  function makeNoise(n) {
    const c = document.createElement('canvas'); c.width = c.height = n;
    const x = c.getContext('2d'), id = x.createImageData(n, n), r = mulberry32(4321);
    for (let i = 0; i < n * n; i++) {
      const v = 120 + (r() + r() + r() - 1.5) * 90;
      id.data[i * 4] = clamp(v, 0, 255); id.data[i * 4 + 1] = clamp(v * 0.98, 0, 255); id.data[i * 4 + 2] = clamp(v * 0.92, 0, 255); id.data[i * 4 + 3] = 255;
    }
    x.putImageData(id, 0, 0);
    return c;
  }
  function post(ctx, t, opt) {
    const W = ctx.canvas.width, H = ctx.canvas.height;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    const vg = ctx.createRadialGradient(W / 2, H / 2, Math.min(W, H) * 0.3, W / 2, H / 2, Math.hypot(W, H) * 0.58);
    vg.addColorStop(0, 'rgba(0,0,0,0)'); vg.addColorStop(1, 'rgba(2,6,4,0.55)');
    ctx.globalAlpha = 1; ctx.fillStyle = vg; ctx.fillRect(0, 0, W, H);
    if (opt.grain !== false) {
      if (!NOISE) NOISE = makeNoise(256);
      const r = mulberry32(FRAME * 7919 + 29);
      const tile = 256 * Math.max(1, Math.round(S));
      const ox = -Math.floor(r() * tile), oy = -Math.floor(r() * tile);
      ctx.globalAlpha = 0.028; ctx.imageSmoothingEnabled = false;
      for (let y = oy; y < H; y += tile) for (let x = ox; x < W; x += tile) ctx.drawImage(NOISE, x, y, tile, tile);
      ctx.imageSmoothingEnabled = true;
    }
    const fo = prog(t, 59.1, 60);
    if (fo > 0) { ctx.globalAlpha = E.ioS(fo); ctx.fillStyle = '#000'; ctx.fillRect(0, 0, W, H); }
    const fi = 1 - prog(t, 0, 0.6);
    if (fi > 0) { ctx.globalAlpha = fi; ctx.fillStyle = '#000'; ctx.fillRect(0, 0, W, H); }
    ctx.globalAlpha = 1;
  }

  function render(ctx, t, opt = {}) {
    const W = ctx.canvas.width, H = ctx.canvas.height;
    PORT = H > W;
    VW = PORT ? 1080 : 1920; VH = PORT ? 1920 : 1080;
    S = W / VW; CX = VW / 2; CY = VH / 2;
    FRAME = Math.round(t * FPS);
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalAlpha = 1; ctx.globalCompositeOperation = 'source-over'; ctx.filter = 'none'; ctx.shadowBlur = 0;
    ctx.setTransform(S, 0, 0, S, 0, 0);
    background(ctx, t);
    GA = 1; motes(ctx, t, PORT ? 60 : 70, E.ioS(prog(t, 0.5, 4)));
    // slow global camera breathing
    const z = 1 + 0.02 * Math.sin(t * 0.12);
    ctx.save(); ctx.translate(CX, CY); ctx.scale(z, z); ctx.translate(-CX, -CY);
    for (const fn of [sceneQuote, sceneTitle, scenePhilosophy, sceneRelease, sceneScratch, sceneFinal]) { GA = 1; ctx.save(); fn(ctx, t); ctx.restore(); }
    GA = 1; ctx.save(); drawPersistentMark(ctx, t); ctx.restore();
    ctx.restore();
    post(ctx, t, opt);
  }

  root.EclipsePhilosophy = {
    DURATION, FPS, render,
    setLogo(img) { LOGO = img || null; },
    fonts: ['200 40px "Inter Display"', '300 40px "Inter Display"', 'italic 300 40px "Inter Display"', '400 40px "Inter Display"', '500 40px "Inter Display"',
      '400 20px "Inter"', '500 20px "Inter"', '400 16px "JetBrains Mono"', '500 16px "JetBrains Mono"'],
  };
})(typeof window !== 'undefined' ? window : globalThis);
