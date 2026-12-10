/*
 * Eclipse Linux — «Beyond the familiar» promo.
 * Deterministic canvas renderer: EclipsePromo.render(ctx, t) draws the frame at time t (seconds).
 * Same code drives the live preview (index.html) and the frame-accurate video export (tools/render.mjs).
 * Layout adapts to the canvas aspect: 16:9 (logical 1920×1080) or 9:16 (logical 1080×1920).
 */
(function (root) {
  'use strict';

  const DURATION = 56;
  const FPS = 30;
  const TAU = Math.PI * 2;

  // ── palette ──────────────────────────────────────────────────────────────
  const COL = {
    bg: '#030504',
    panel: 'rgba(11,15,13,0.97)',
    graphite: '#141A17',
    graphite2: '#1C2420',
    green: '#3BE68A',
    greenHi: '#B4FFD5',
    greenMid: '#22B465',
    greenDeep: '#0C3F25',
    white: '#F1F5F2',
    soft: '#CFE3D7',
    gray: '#8D9992',
    out: '#93A39A',
    dim: '#56625B',
  };
  const ga = (a) => `rgba(59,230,138,${a})`;
  const wa = (a) => `rgba(241,245,242,${a})`;
  const ka = (a) => `rgba(3,5,4,${a})`;

  const F = {
    disp: (wt, px) => `${wt} ${px}px "Inter Display", "Inter", sans-serif`,
    ui: (wt, px) => `${wt} ${px}px "Inter", sans-serif`,
    mono: (wt, px) => `${wt} ${px}px "JetBrains Mono", "DejaVu Sans Mono", monospace`,
  };

  // ── math ─────────────────────────────────────────────────────────────────
  const clamp = (x, a = 0, b = 1) => (x < a ? a : x > b ? b : x);
  const lerp = (a, b, t) => a + (b - a) * t;
  const prog = (t, a, b) => clamp((t - a) / (b - a));
  const E = {
    lin: (x) => x,
    outQ: (x) => 1 - (1 - x) * (1 - x),
    inQ: (x) => x * x,
    outC: (x) => 1 - Math.pow(1 - x, 3),
    inC: (x) => x * x * x,
    ioC: (x) => (x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2),
    outE: (x) => (x >= 1 ? 1 : 1 - Math.pow(2, -10 * x)),
    inE: (x) => (x <= 0 ? 0 : Math.pow(2, 10 * x - 10)),
    ioS: (x) => -(Math.cos(Math.PI * x) - 1) / 2,
    outBack: (x) => { const c1 = 1.5, c3 = c1 + 1; return 1 + c3 * Math.pow(x - 1, 3) + c1 * Math.pow(x - 1, 2); },
  };
  // 0→1 over [a, a+fin], 1→0 over [b-fout, b]
  const win = (t, a, b, fin = 0.5, fout = 0.5, ef = E.ioS) => ef(prog(t, a, a + fin)) * (1 - ef(prog(t, b - fout, b)));

  function mulberry32(a) {
    return function () {
      a |= 0; a = (a + 0x6d2b79f5) | 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }
  const hash = (n) => { const x = Math.sin(n * 127.1 + 311.7) * 43758.5453; return x - Math.floor(x); };
  const noise1 = (x) => { const i = Math.floor(x), f = x - i, u = f * f * (3 - 2 * f); return lerp(hash(i), hash(i + 1), u); };

  // ── frame state ──────────────────────────────────────────────────────────
  let S = 1, GA = 1, VW = 1920, VH = 1080, PORT = false, CX = 960, CY = 540, FRAME = 0;
  let LOGO = null; // optional official logo (HTMLImageElement / ImageBitmap)

  const al = (ctx, a = 1) => { ctx.globalAlpha = clamp(GA * a); };

  // ── offscreen buffers ────────────────────────────────────────────────────
  const BUF = {};
  function buffer(key, wpx, hpx) {
    wpx = Math.max(2, Math.ceil(wpx)); hpx = Math.max(2, Math.ceil(hpx));
    let c = BUF[key];
    if (!c || c.width !== wpx || c.height !== hpx) {
      c = document.createElement('canvas');
      c.width = wpx; c.height = hpx;
      BUF[key] = c;
    }
    return c;
  }
  // Draw into a panel buffer in logical units (w × h) at resolution res px/unit.
  function panelBuffer(key, w, h, res, draw) {
    const c = buffer(key, w * res, h * res);
    const x = c.getContext('2d');
    x.setTransform(1, 0, 0, 1, 0, 0);
    x.globalAlpha = 1; x.globalCompositeOperation = 'source-over'; x.filter = 'none'; x.shadowBlur = 0;
    x.clearRect(0, 0, c.width, c.height);
    x.setTransform(c.width / w, 0, 0, c.height / h, 0, 0);
    const keep = GA; GA = 1;
    draw(x);
    GA = keep;
    return { img: c, w, h };
  }
  function blurred(key, pb, px) {
    if (px < 0.35) return pb;
    const src = pb.img;
    const c = buffer(key, src.width, src.height);
    const x = c.getContext('2d');
    x.setTransform(1, 0, 0, 1, 0, 0); x.globalAlpha = 1; x.clearRect(0, 0, c.width, c.height);
    x.filter = `blur(${(px * src.width / pb.w).toFixed(2)}px)`;
    x.drawImage(src, 0, 0);
    x.filter = 'none';
    return { img: c, w: pb.w, h: pb.h };
  }

  // ── 3D: perspective panels (yaw only) drawn as thin affine strips ───────
  function proj(cam, X, Y, Z) {
    const k = cam.f / Math.max(1, Z - cam.z);
    return { x: cam.cx + (X - cam.x) * k, y: cam.cy + (Y - cam.y) * k, k };
  }
  function drawPanel3D(ctx, pb, cam, X, Y, Z, yaw, alpha, strips = 56) {
    if (alpha <= 0.002) return;
    const a = clamp(GA * alpha);
    let target = ctx;
    let layer = null;
    if (a < 0.995) { // composite through a layer so strip overlaps don't show while fading
      layer = buffer('layer3d', ctx.canvas.width, ctx.canvas.height);
      target = layer.getContext('2d');
      target.setTransform(1, 0, 0, 1, 0, 0);
      target.globalAlpha = 1; target.clearRect(0, 0, layer.width, layer.height);
      target.setTransform(ctx.getTransform());
    }
    const base = target.getTransform();
    const img = pb.img, w = pb.w, h = pb.h;
    const cs = Math.cos(yaw), sn = Math.sin(yaw);
    const sh = img.height;
    if (layer === null) target.globalAlpha = 1;
    for (let i = 0; i < strips; i++) {
      const u0 = i / strips, u1 = (i + 1) / strips;
      const lx0 = (u0 - 0.5) * w, lx1 = (u1 - 0.5) * w;
      const p0 = proj(cam, X + lx0 * cs, Y - h / 2, Z + lx0 * sn);
      const p0b = proj(cam, X + lx0 * cs, Y + h / 2, Z + lx0 * sn);
      const p1 = proj(cam, X + lx1 * cs, Y - h / 2, Z + lx1 * sn);
      const sx = u0 * img.width, sw = (u1 - u0) * img.width;
      const ov = i < strips - 1 ? 1.2 : 0;
      const m = new DOMMatrix([(p1.x - p0.x) / sw, (p1.y - p0.y) / sw, 0, (p0b.y - p0.y) / sh, p0.x, p0.y]);
      target.setTransform(base.multiply(m));
      target.drawImage(img, sx, 0, Math.min(sw + ov, img.width - sx), sh, 0, 0, Math.min(sw + ov, img.width - sx), sh);
    }
    target.setTransform(base);
    if (layer) {
      const keep = ctx.getTransform();
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.globalAlpha = a;
      ctx.drawImage(layer, 0, 0);
      ctx.setTransform(keep);
    }
  }
  // projected corner of a panel (for 2D annotations)
  function panelPoint(cam, X, Y, Z, yaw, lx, ly) {
    return proj(cam, X + lx * Math.cos(yaw), Y + ly, Z + lx * Math.sin(yaw));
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

  // Word-by-word masked reveal. lines: string[]; (x, y) = first baseline.
  function caption(ctx, lines, x, y, t, tIn, tOut, o = {}) {
    const size = o.size || 60, lh = o.lh || size * 1.16, stagger = o.stagger ?? 0.085, dur = o.dur ?? 0.75;
    const f = F.disp(o.weight || 500, size), tr = o.tr ?? -size * 0.012;
    const outP = E.ioC(prog(t, tOut, tOut + 0.55));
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
      ctx.save();
      ctx.beginPath(); ctx.rect(cx - 40, ly - size * 1.08, total + 80, size * 1.42); ctx.clip();
      for (let k = 0; k < words.length; k++) {
        const t0 = tIn + wi * stagger; wi++;
        const p = E.outE(prog(t, t0, t0 + dur));
        const dy = (1 - p) * size * 1.05 - outP * size * 0.35;
        font(ctx, f, tr);
        ctx.fillStyle = o.color || COL.white; ctx.textAlign = 'left'; ctx.textBaseline = 'alphabetic';
        al(ctx, (0.25 + 0.75 * p) * (1 - outP) * (p > 0 ? 1 : 0));
        ctx.fillText(words[k], cx, ly + dy);
        cx += widths[k] + space;
      }
      ctx.restore();
    }
  }

  function chapter(ctx, num, label, x, y, t, tIn, tOut) {
    const p = E.outC(prog(t, tIn, tIn + 0.9)), q = 1 - E.ioC(prog(t, tOut, tOut + 0.5));
    if (p <= 0 || q <= 0) return;
    al(ctx, p * q);
    ctx.fillStyle = COL.green; ctx.fillRect(x, y - 5, 34 * p, 2);
    text(ctx, num, x + 48, y, F.mono(600, 15), COL.green, p * q, 'left', 2);
    text(ctx, label, x + 82, y, F.mono(400, 15), COL.gray, p * q, 'left', 4);
  }

  function lowerShade(ctx, a, from = 0.58) {
    if (a <= 0) return;
    const g = ctx.createLinearGradient(0, VH * from, 0, VH);
    g.addColorStop(0, ka(0)); g.addColorStop(0.55, ka(0.72)); g.addColorStop(1, ka(0.92));
    al(ctx, a); ctx.fillStyle = g; ctx.fillRect(0, VH * from, VW, VH * (1 - from) + 2);
  }

  // ── dust / bokeh particles ───────────────────────────────────────────────
  function dust(ctx, t, cam, n, seed, a) {
    if (a <= 0) return;
    const r = mulberry32(seed);
    ctx.globalCompositeOperation = 'lighter';
    for (let i = 0; i < n; i++) {
      const bx = (r() * 2 - 1) * 2200, by = (r() * 2 - 1) * 1500, bz = r() * 3000 - 400;
      const sp = 8 + r() * 18, ph = r() * TAU, sz = 0.6 + r() * 1.8, br = 0.25 + 0.75 * r();
      const X = bx + Math.sin(t * 0.21 + ph) * sp * 2.5;
      let Y = by - ((t * sp + 3000) % 3000) + 1500;
      const Z = bz;
      if (Z - cam.z < 120) continue;
      const p = proj(cam, X, Y, Z);
      if (p.x < -40 || p.x > VW + 40 || p.y < -40 || p.y > VH + 40) continue;
      const depthFade = clamp(1 - (Z - cam.z) / 4200);
      const tw2 = 0.6 + 0.4 * Math.sin(t * 1.7 + ph * 3);
      al(ctx, a * br * depthFade * tw2 * 0.55);
      ctx.fillStyle = COL.green;
      ctx.beginPath(); ctx.arc(p.x, p.y, Math.max(0.4, sz * p.k * 1.4), 0, TAU); ctx.fill();
    }
    ctx.globalCompositeOperation = 'source-over';
  }

  // ── eclipse mark (placeholder brand mark; swapped for the official logo if provided) ──
  function markCore(r, cres, glow, ps) {
    // sun disc + moon, rendered at device resolution so it can fade as one piece
    const half = r * 2.0;
    const res = ps;
    return panelBuffer('markcore', half * 2, half * 2, res, (c) => {
      const x = half, y = half;
      const lg = c.createLinearGradient(x - r, y + r, x + r, y - r);
      lg.addColorStop(0, COL.greenHi); lg.addColorStop(0.42, COL.green); lg.addColorStop(1, COL.greenMid);
      c.fillStyle = lg;
      c.shadowColor = ga(0.9); c.shadowBlur = r * 0.5 * res * (0.35 + 0.65 * glow);
      c.beginPath(); c.arc(x, y, r, 0, TAU); c.fill();
      c.shadowColor = 'rgba(210,255,230,0.95)'; c.shadowBlur = r * 0.12 * res;
      c.fill();
      c.shadowBlur = 0;
      const d = cres * r * 0.115, ang = -Math.PI / 4;
      const mx = x + Math.cos(ang) * d, my = y + Math.sin(ang) * d, mr = r * 0.962;
      const mg = c.createRadialGradient(mx + mr * 0.25, my - mr * 0.25, mr * 0.1, mx, my, mr);
      mg.addColorStop(0, '#0A0F0C'); mg.addColorStop(1, '#020303');
      c.fillStyle = mg;
      c.beginPath(); c.arc(mx, my, mr, 0, TAU); c.fill();
    });
  }

  // st: {draw, glow, cres, bead, rays, rot, alpha, logo}
  function drawMark(ctx, x, y, r, st) {
    const a = st.alpha ?? 1;
    if (a <= 0) return;
    const ps = Math.hypot(ctx.getTransform().a, ctx.getTransform().b);
    const glow = st.glow || 0, draw = st.draw ?? 1, cres = st.cres ?? 1, logo = LOGO ? (st.logo || 0) : 0;
    ctx.save();
    // corona haze
    if (glow > 0) {
      const R = r * (2.5 + 0.9 * glow);
      let gr;
      if (logo > 0) { // official logo: keep the disc interior clear, corona only outside the ring
        const k0 = (r * 0.98) / R, span = 1 - k0;
        gr = ctx.createRadialGradient(x, y, 0, x, y, R);
        gr.addColorStop(0, ga(0)); gr.addColorStop(k0, ga(0)); gr.addColorStop(Math.min(1, k0 + 0.02), ga(0.32 * glow));
        gr.addColorStop(k0 + 0.16 * span, ga(0.11 * glow)); gr.addColorStop(k0 + 0.45 * span, ga(0.035 * glow)); gr.addColorStop(1, ga(0));
      } else {
        gr = ctx.createRadialGradient(x, y, r * 0.92, x, y, R);
        gr.addColorStop(0, ga(0.32 * glow)); gr.addColorStop(0.16, ga(0.11 * glow));
        gr.addColorStop(0.45, ga(0.035 * glow)); gr.addColorStop(1, ga(0));
      }
      al(ctx, a); ctx.fillStyle = gr; ctx.beginPath(); ctx.arc(x, y, R, 0, TAU); ctx.fill();
    }
    // corona rays
    const rays = st.rays || 0;
    if (rays > 0) {
      ctx.globalCompositeOperation = 'lighter';
      ctx.lineCap = 'round';
      ctx.strokeStyle = COL.green;
      const N = 150, rot = st.rot || 0;
      for (let i = 0; i < N; i++) {
        const ang = (i / N) * TAU + rot + (hash(i * 3.17) - 0.5) * 0.05;
        const nz = noise1(i * 0.43 + rot * 2.2 + 11);
        const len = r * (0.08 + (0.25 + 1.15 * Math.pow(nz, 2.4) + 0.35 * hash(i * 7.7)) * rays);
        const r0 = r * 1.03;
        const cx0 = Math.cos(ang), sy0 = Math.sin(ang);
        ctx.lineWidth = 0.9 + 0.8 * hash(i * 1.3);
        al(ctx, a * 0.05 * rays * (0.5 + nz));
        ctx.beginPath(); ctx.moveTo(x + cx0 * r0, y + sy0 * r0); ctx.lineTo(x + cx0 * (r0 + len), y + sy0 * (r0 + len)); ctx.stroke();
        al(ctx, a * 0.09 * rays * (0.4 + nz));
        ctx.beginPath(); ctx.moveTo(x + cx0 * r0, y + sy0 * r0); ctx.lineTo(x + cx0 * (r0 + len * 0.35), y + sy0 * (r0 + len * 0.35)); ctx.stroke();
      }
      ctx.globalCompositeOperation = 'source-over';
    }
    // drawn outline (scene 1 intro)
    const outlineA = (1 - clamp(glow * 1.4)) * (draw > 0 ? 1 : 0);
    if (outlineA > 0.001 && draw > 0) {
      const a0 = -Math.PI / 2, a1 = a0 + TAU * draw;
      ctx.globalCompositeOperation = 'lighter';
      ctx.lineCap = 'round';
      for (const [lw, aa] of [[22, 0.03], [10, 0.08], [4, 0.22], [1.6, 0.95]]) {
        ctx.lineWidth = lw; ctx.strokeStyle = lw < 2 ? COL.greenHi : COL.green;
        al(ctx, a * aa * outlineA);
        ctx.beginPath(); ctx.arc(x, y, r, a0, a1); ctx.stroke();
      }
      if (draw < 1) { // bright head
        const hx = x + Math.cos(a1) * r, hy = y + Math.sin(a1) * r;
        const hg = ctx.createRadialGradient(hx, hy, 0, hx, hy, r * 0.22);
        hg.addColorStop(0, 'rgba(220,255,235,0.9)'); hg.addColorStop(0.2, ga(0.35)); hg.addColorStop(1, ga(0));
        al(ctx, a * outlineA); ctx.fillStyle = hg; ctx.beginPath(); ctx.arc(hx, hy, r * 0.22, 0, TAU); ctx.fill();
      }
      ctx.globalCompositeOperation = 'source-over';
    }
    // core (sun + moon)
    const coreA = clamp(glow * 1.6) * (1 - logo);
    if (coreA > 0.001) {
      const pb = markCore(r, cres, glow, ps);
      al(ctx, a * coreA);
      ctx.drawImage(pb.img, x - pb.w / 2, y - pb.h / 2, pb.w, pb.h);
    }
    // official logo (if supplied)
    if (logo > 0.001) {
      const iw = LOGO.width || LOGO.naturalWidth, ih = LOGO.height || LOGO.naturalHeight;
      const box = r * 2.3, sc = Math.min(box / iw, box / ih);
      al(ctx, a * logo);
      ctx.drawImage(LOGO, x - (iw * sc) / 2, y - (ih * sc) / 2, iw * sc, ih * sc);
    }
    // diamond-ring bead + anamorphic streak
    const bead = st.bead || 0;
    if (bead > 0.001) {
      const ang = -Math.PI / 4, bx = x + Math.cos(ang) * r * 0.99, by = y + Math.sin(ang) * r * 0.99;
      ctx.globalCompositeOperation = 'lighter';
      const R = r * (0.18 + 0.42 * bead);
      const bg = ctx.createRadialGradient(bx, by, 0, bx, by, R);
      bg.addColorStop(0, 'rgba(255,255,255,1)'); bg.addColorStop(0.12, 'rgba(200,255,225,0.85)');
      bg.addColorStop(0.4, ga(0.25)); bg.addColorStop(1, ga(0));
      al(ctx, a * bead); ctx.fillStyle = bg; ctx.beginPath(); ctx.arc(bx, by, R, 0, TAU); ctx.fill();
      streak(ctx, bx, by, r * 9 * bead, Math.max(1.2, r * 0.025), a * bead * 0.9);
      ctx.globalCompositeOperation = 'source-over';
    }
    ctx.restore();
  }

  function streak(ctx, x, y, len, th, a) {
    const g = ctx.createLinearGradient(x - len / 2, 0, x + len / 2, 0);
    g.addColorStop(0, ga(0)); g.addColorStop(0.42, ga(0.35)); g.addColorStop(0.5, 'rgba(230,255,240,1)');
    g.addColorStop(0.58, ga(0.35)); g.addColorStop(1, ga(0));
    al(ctx, a); ctx.fillStyle = g;
    ctx.beginPath(); ctx.ellipse(x, y, len / 2, th, 0, 0, TAU); ctx.fill();
  }

  function wordmark(ctx, x, y, size, p, stacked) {
    const e = E.outE(clamp(p));
    if (e <= 0.001) return;
    const tr = lerp(size * 0.62, size * 0.16, e);
    const f1 = F.disp(600, size), f2 = F.disp(300, size);
    if (!stacked) {
      const w1 = tw(ctx, 'ECLIPSE', f1, tr), w2 = tw(ctx, 'LINUX', f2, tr), gap = size * 0.34 + tr;
      const sx = x - (w1 + gap + w2) / 2;
      text(ctx, 'ECLIPSE', sx, y, f1, COL.white, e, 'left', tr);
      text(ctx, 'LINUX', sx + w1 + gap, y, f2, COL.white, e * 0.94, 'left', tr);
    } else {
      text(ctx, 'ECLIPSE', x, y, f1, COL.white, e, 'center', tr);
      text(ctx, 'LINUX', x, y + size * 1.06, f2, COL.white, e * 0.94, 'center', tr);
    }
  }

  // ── window chrome & terminal ─────────────────────────────────────────────
  function windowChrome(c, w, h, title, o = {}) {
    const R = o.radius ?? 12, tb = o.titleBar ?? 36;
    c.save();
    c.beginPath(); c.roundRect(0.5, 0.5, w - 1, h - 1, R);
    c.fillStyle = o.bg || COL.panel; c.fill();
    c.clip();
    const gr = c.createLinearGradient(0, 0, 0, h);
    gr.addColorStop(0, 'rgba(255,255,255,0.035)'); gr.addColorStop(0.4, 'rgba(255,255,255,0)');
    c.fillStyle = gr; c.fillRect(0, 0, w, h);
    if (tb > 0) {
      c.fillStyle = 'rgba(255,255,255,0.028)'; c.fillRect(0, 0, w, tb);
      c.fillStyle = 'rgba(140,200,165,0.13)'; c.fillRect(0, tb, w, 1);
      for (let i = 0; i < 3; i++) { c.fillStyle = '#28322D'; c.beginPath(); c.arc(20 + i * 19, tb / 2, 5.5, 0, TAU); c.fill(); }
      if (title) {
        font(c, F.ui(500, 13.5), 0.2); c.fillStyle = COL.gray; c.textAlign = 'center'; c.textBaseline = 'middle';
        c.fillText(title, w / 2, tb / 2 + 1);
      }
    }
    c.restore();
    c.save();
    c.beginPath(); c.roundRect(0.5, 0.5, w - 1, h - 1, R);
    c.strokeStyle = o.border || 'rgba(120,200,155,0.30)'; c.lineWidth = 1; c.stroke();
    c.restore();
  }

  const P = (path) => ({ path });
  const PC = (path) => ({ path, chroot: true });
  function promptParts(p) {
    if (p === '>') return [['> ', COL.dim]];
    if (p.chroot) return [['(lfs chroot) ', COL.gray], ['root', COL.green], [':', COL.gray], [p.path, COL.soft], ['# ', COL.gray]];
    return [['lfs@eclipse', COL.green], [':', COL.gray], [p.path, COL.soft], ['$ ', COL.gray]];
  }
  function termState(script, t) {
    const lines = []; let cursor = false, typing = false;
    for (const e of script) {
      if (t < e.at) break;
      if (e.cmd !== undefined) {
        const n = Math.min(e.cmd.length, Math.floor((t - e.at) * (e.speed || 40)));
        lines.push({ p: e.prompt, c: e.cmd.slice(0, n) });
        cursor = true; typing = n < e.cmd.length;
      } else if (e.out) {
        const n = Math.min(e.out.length, Math.floor((t - e.at) * (e.rate || 40)) + 1);
        for (let i = 0; i < n; i++) lines.push({ o: e.out[i] });
        cursor = false;
      } else if (e.clear) {
        lines.length = 0;
      }
    }
    return { lines, cursor, typing };
  }
  const OUTCOL = { g: COL.green, w: COL.white, d: COL.dim, y: COL.greenHi, s: COL.soft };
  function drawTerm(c, x, y, w, h, st, t, fs = 16.5, lh = 24.5) {
    c.save();
    c.beginPath(); c.rect(x, y, w, h); c.clip();
    font(c, F.mono(400, fs), 0);
    const cw = c.measureText('M').width;
    c.textBaseline = 'alphabetic'; c.textAlign = 'left';
    const max = Math.floor(h / lh);
    const lines = st.lines.slice(-max);
    lines.forEach((ln, i) => {
      const yy = y + (i + 1) * lh - lh * 0.28;
      let xx = x;
      if (ln.p !== undefined) {
        for (const [s, col] of promptParts(ln.p)) { c.fillStyle = col; c.fillText(s, xx, yy); xx += s.length * cw; }
        c.fillStyle = COL.white; c.fillText(ln.c, xx, yy); xx += ln.c.length * cw;
        if (i === lines.length - 1 && st.cursor && (st.typing || Math.floor(t * 2.4) % 2 === 0)) {
          c.fillStyle = ga(0.85); c.fillRect(xx + 1, yy - fs * 0.82, cw * 0.95, fs * 1.05);
        }
      } else {
        let s = ln.o, col = COL.out;
        if (s.length > 1 && s[0] === '§') { col = OUTCOL[s[1]] || col; s = s.slice(2); }
        c.fillStyle = col; c.fillText(s, xx, yy);
      }
    });
    c.restore();
  }

  // simple shell highlighter for the source-code panel
  function hlShell(line) {
    if (/^\s*#/.test(line)) return [[line, COL.dim]];
    const out = [];
    const re = /("(?:[^"\\]|\\.)*"|\$\{[^}]*\}|\$\([^)]*\)|\$[A-Za-z_][A-Za-z0-9_]*|--?[a-z][\w-]*(?:=)?|\b(?:set|export|local|shift|echo|tar|pushd|popd|mkdir|cd|make|source|build|return)\b|[A-Za-z_][\w-]*\(\)|\s+|.)/g;
    let m;
    while ((m = re.exec(line))) {
      const s = m[0];
      let col = COL.out;
      if (s[0] === '"') col = '#9FE8BF';
      else if (s[0] === '$') col = COL.green;
      else if (s[0] === '-' && s.length > 1) col = COL.soft;
      else if (/\(\)$/.test(s)) col = COL.white;
      else if (/^(set|export|local|shift|echo|tar|pushd|popd|mkdir|cd|make|source|build|return)$/.test(s)) col = COL.white;
      if (out.length && out[out.length - 1][1] === col) out[out.length - 1][0] += s; else out.push([s, col]);
    }
    return out;
  }

  // ── content ──────────────────────────────────────────────────────────────
  const CODE = [
    '#!/bin/bash',
    '# eclipse-build — стадия 1: кросс-тулчейн',
    'set -euo pipefail',
    '',
    'export LFS=/mnt/lfs',
    'export LFS_TGT=$(uname -m)-lfs-linux-gnu',
    'export PATH=$LFS/tools/bin:$PATH',
    '',
    'build() {',
    '  local pkg="$1"; shift',
    '  echo ">> ${pkg}"',
    '  tar -xf "$LFS/sources/${pkg}.tar.xz" -C "$WORK"',
    '  pushd "$WORK/${pkg}" >/dev/null',
    '  mkdir -p build && cd build',
    '  "$@"',
    '  make -j"$(nproc)"',
    '  make install',
    '  popd >/dev/null',
    '}',
    '',
    'build binutils-2.44 ../configure \\',
    '  --prefix="$LFS/tools" --with-sysroot="$LFS" \\',
    '  --target="$LFS_TGT" --disable-nls --disable-werror',
    '',
    'build gcc-14.2.0 ../configure \\',
    '  --target="$LFS_TGT" --prefix="$LFS/tools" \\',
    '  --with-newlib --without-headers \\',
    '  --enable-languages=c,c++',
    '',
    '# стадия 2: временные инструменты → chroot',
  ];

  const CU_FILES = ['ls', 'cp', 'mv', 'rm', 'cat', 'chmod', 'chown', 'dd', 'df', 'du', 'echo', 'env', 'head', 'tail', 'sort', 'uniq', 'wc', 'mkdir', 'ln', 'touch', 'date', 'stat', 'sync', 'tr', 'cut', 'paste', 'seq', 'tee', 'md5sum', 'sha256sum', 'base64', 'install', 'readlink', 'realpath', 'split', 'printf', 'nproc', 'uname', 'id', 'whoami', 'basename', 'dirname', 'expr', 'factor', 'join', 'nl', 'od', 'pr', 'ptx', 'shuf', 'tac', 'test', 'timeout', 'truncate', 'tsort', 'unexpand'];
  function cuLines(n, seed) {
    const r = mulberry32(seed), out = [];
    for (let i = 0; i < n; i++) {
      const f = CU_FILES[Math.floor(r() * CU_FILES.length)];
      const k = r();
      if (k < 0.72) out.push(`  CC       src/${f}.o`);
      else if (k < 0.88) out.push(`§s  CCLD     src/${f}`);
      else if (k < 0.96) out.push(`  GEN      man/${f}.1`);
      else out.push(`  CC       lib/${['xmalloc', 'hash', 'quotearg', 'fts', 'mbrtowc', 'openat-die', 'utimens'][Math.floor(r() * 7)]}.o`);
    }
    return out;
  }
  const GCC_SRC = ['tree-ssa.cc', 'cfgexpand.cc', 'ipa-inline.cc', 'gimple.cc', 'expr.cc', 'combine.cc', 'lra.cc', 'fold-const.cc', 'varasm.cc', 'emit-rtl.cc', 'tree-vect-loop.cc', 'reload1.cc', 'dwarf2out.cc', 'ira.cc', 'gimplify.cc', 'tree-ssa-sccvn.cc', 'cgraph.cc', 'predict.cc', 'cse.cc', 'df-scan.cc'];
  const gccLines = (n, seed) => { const r = mulberry32(seed), o = []; for (let i = 0; i < n; i++) { const f = GCC_SRC[Math.floor(r() * GCC_SRC.length)]; o.push(`g++ -fno-PIE -c -O2 -DIN_GCC -DCROSS_DIRECTORY_STRUCTURE ../../gcc/${f} -o ${f.replace('.cc', '.o')}`); } return o; };
  const GLIBC_SRC = ['elf/dl-load.c', 'elf/rtld.c', 'malloc/malloc.c', 'stdio-common/vfprintf.c', 'string/memcpy.c', 'nptl/pthread_create.c', 'libio/fileops.c', 'posix/fork.c', 'time/mktime.c', 'iconv/gconv.c', 'locale/setlocale.c', 'misc/syslog.c'];
  const glibcLines = (n, seed) => { const r = mulberry32(seed), o = []; for (let i = 0; i < n; i++) { const f = GLIBC_SRC[Math.floor(r() * GLIBC_SRC.length)]; o.push(`x86_64-lfs-linux-gnu-gcc ../${f} -c -std=gnu11 -O2 -Wall -fPIC -o ${f.split('/').pop().replace('.c', '.os')}`); } return o; };

  const TERM2 = [
    { at: 8.55, prompt: P('~'), cmd: 'echo $LFS', speed: 24 },
    { at: 9.05, out: ['/mnt/lfs'] },
    { at: 9.2, prompt: P('~'), cmd: 'cd $LFS/sources && tar -xf coreutils-9.6.tar.xz', speed: 46 },
    { at: 10.35, prompt: P('/mnt/lfs/sources'), cmd: 'cd coreutils-9.6 && ./configure --prefix=/usr', speed: 46 },
    { at: 11.45, out: [
      'checking for a BSD-compatible install... /usr/bin/install -c',
      'checking whether build environment is sane... yes',
      'checking for a race-free mkdir -p... /usr/bin/mkdir -p',
      'checking for gawk... gawk',
      'checking whether make sets $(MAKE)... yes',
      'checking for gcc... gcc',
      'checking whether the C compiler works... yes',
      'checking for C compiler default output file name... a.out',
      'checking whether we are cross compiling... no',
      'checking for suffix of object files... o',
      'checking whether the compiler supports GNU C... yes',
      'checking how to run the C preprocessor... gcc -E',
      'checking for grep that handles long lines and -e... /usr/bin/grep',
      'checking for egrep... /usr/bin/grep -E',
      'checking for sys/types.h... yes',
      'checking for stdint.h... yes',
      '§sconfig.status: creating Makefile',
      '§sconfig.status: creating lib/config.h',
    ], rate: 19 },
    { at: 12.55, prompt: P('/mnt/lfs/sources/coreutils-9.6'), cmd: 'make -j$(nproc)', speed: 30 },
    { at: 13.15, out: cuLines(120, 7), rate: 24 },
  ];

  const TERM3 = [
    { at: 15.0, prompt: P('~'), cmd: 'bash version-check.sh', speed: 400 },
    { at: 15.05, out: [
      'OK:    Coreutils 9.6     >= 8.1', 'OK:    Bash      5.2.37  >= 3.2', 'OK:    Binutils  2.44    >= 2.13.1',
      'OK:    Bison     3.8.2   >= 2.7', 'OK:    Diffutils 3.11    >= 2.8.1', 'OK:    Findutils 4.10.0  >= 4.2.31',
      'OK:    Gawk      5.3.1   >= 4.0.1', 'OK:    GCC       14.2.0  >= 5.2', 'OK:    Grep      3.11    >= 2.5.1',
      'OK:    Make      4.4.1   >= 4.0', 'OK:    Perl      5.40.1  >= 5.8.8', 'OK:    Python    3.13.2  >= 3.4',
      'OK:    Texinfo   7.2     >= 5.0', 'OK:    Xz        5.6.4   >= 5.0.0', 'OK:    Linux Kernel 6.13.4 >= 5.4',
      '§gOK:    g++ works', '§gOK:    nproc reports 16 logical cores available',
    ], rate: 400 },
    { at: 15.2, prompt: P('~'), cmd: 'cd $LFS/sources', speed: 400 },
    { at: 16.25, prompt: P('/mnt/lfs/sources'), cmd: 'cd binutils-2.44 && mkdir -v build && cd build', speed: 70 },
    { at: 16.95, out: ["mkdir: created directory 'build'"] },
    { at: 17.05, prompt: P('…/binutils-2.44/build'), cmd: '../configure --prefix=$LFS/tools --with-sysroot=$LFS \\', speed: 95 },
    { at: 17.65, prompt: '>', cmd: '  --target=$LFS_TGT --disable-nls --enable-gprofng=no \\', speed: 110 },
    { at: 18.15, prompt: '>', cmd: '  --disable-werror --enable-new-dtags', speed: 110 },
    { at: 18.5, out: [
      'checking build system type... x86_64-pc-linux-gnu',
      'checking host system type... x86_64-pc-linux-gnu',
      '§gchecking target system type... x86_64-lfs-linux-gnu',
      'checking for a BSD-compatible install... /usr/bin/install -c',
      'checking whether ln works... yes',
      'checking for gcc... gcc',
      'configure: creating ./config.status',
      '§sconfig.status: creating Makefile',
    ], rate: 22 },
    { at: 19.15, prompt: P('…/gcc-14.2.0/build'), cmd: '../configure --target=$LFS_TGT --prefix=$LFS/tools \\', speed: 110 },
    { at: 19.65, prompt: '>', cmd: '  --with-glibc-version=2.41 --with-sysroot=$LFS \\', speed: 120 },
    { at: 20.08, prompt: '>', cmd: '  --with-newlib --without-headers --enable-default-pie \\', speed: 120 },
    { at: 20.55, prompt: '>', cmd: '  --disable-nls --disable-shared --disable-multilib \\', speed: 120 },
    { at: 21.0, prompt: '>', cmd: '  --enable-languages=c,c++ && make', speed: 120 },
    { at: 21.35, out: ["§smake[1]: Entering directory '/mnt/lfs/sources/gcc-14.2.0/build'"].concat(gccLines(40, 3)), rate: 30 },
    { at: 22.05, prompt: P('…/linux-6.13.4'), cmd: 'make headers && cp -r usr/include $LFS/usr', speed: 120 },
    { at: 22.45, prompt: P('…/glibc-2.41/build'), cmd: '../configure --prefix=/usr --host=$LFS_TGT \\', speed: 120 },
    { at: 22.85, prompt: '>', cmd: '  --build=$(../scripts/config.guess) --enable-kernel=5.4 \\', speed: 130 },
    { at: 23.3, prompt: '>', cmd: '  --disable-nscd libc_cv_slibdir=/usr/lib && make', speed: 130 },
    { at: 23.7, out: ["§smake[2]: Entering directory '/mnt/lfs/sources/glibc-2.41/elf'"].concat(glibcLines(24, 9)), rate: 40 },
    { at: 24.3, prompt: P('~'), cmd: "echo 'int main(){}' | $LFS_TGT-gcc -xc - && readelf -l a.out | grep ld-linux", speed: 150 },
    { at: 24.95, out: ['§g      [Requesting program interpreter: /lib64/ld-linux-x86-64.so.2]'] },
    { at: 25.05, prompt: P('~'), cmd: 'sudo chroot "$LFS" /usr/bin/env -i HOME=/root PS1=\'(lfs chroot) \\u:\\w\\$ \' /bin/bash --login', speed: 230 },
    { at: 25.5, prompt: PC('/'), cmd: 'cat /etc/os-release', speed: 70 },
    { at: 25.78, out: ['§wNAME="Eclipse Linux"', '§wPRETTY_NAME="Eclipse Linux (development build)"', 'ID=eclipse', 'HOME_URL="https://eclipse-linux.site"'], rate: 30 },
    { at: 26.0, prompt: PC('/'), cmd: 'cat /etc/fstab', speed: 60 },
    { at: 26.3, out: [
      '§d# file system  mount-point  type    options              dump  fsck',
      '/dev/sda2      /            ext4    defaults             1     1',
      'proc           /proc        proc    nosuid,noexec,nodev  0     0',
      'sysfs          /sys         sysfs   nosuid,noexec,nodev  0     0',
      'tmpfs          /run         tmpfs   defaults             0     0',
    ], rate: 30 },
    { at: 26.65, prompt: PC('/'), cmd: 'ls /usr/share/eclipse/branding', speed: 60 },
    { at: 27.2, out: ['§gboot-splash/  icons/  wallpapers/  os-logo.svg'] },
    { at: 27.3, prompt: PC('/'), cmd: '', speed: 10 },
  ];

  const STAGES = [
    { n: 'Binutils', d: 'проход 1 · кросс-тулчейн', a: 16.25, b: 19.15 },
    { n: 'GCC', d: 'проход 1 · кросс-компилятор', a: 19.15, b: 22.0 },
    { n: 'Linux API Headers', d: 'заголовки ядра', a: 22.0, b: 22.45 },
    { n: 'Glibc', d: 'системная библиотека C', a: 22.45, b: 24.3 },
    { n: 'Libstdc++', d: 'стандартная библиотека C++', a: 24.3, b: 24.75 },
    { n: 'Временные инструменты', d: 'подготовка chroot', a: 24.75, b: 25.2 },
    { n: 'Базовая система', d: 'сборка внутри chroot', a: 25.2, b: 25.95 },
    { n: 'Конфигурация системы', d: 'загрузка · fstab · ядро', a: 25.95, b: 26.65 },
    { n: 'Брендинг Eclipse', d: 'собственная визуальная идентичность', a: 26.65, b: 27.3 },
    { n: 'EPkg · формат .ecx', d: 'собственный пакетный менеджер', planned: true },
  ];

  // ── scenes ───────────────────────────────────────────────────────────────
  function defaultCam(z = -1400) { return { x: 0, y: 0, z, f: 1400, cx: CX, cy: CY }; }

  // Scene 1 — the beginning (0–8.6 s)
  function scene1(ctx, t) {
    const L = PORT
      ? { y: CY - 210, r: 132, wmY: CY + 60, wm: 66, stacked: false, capY: CY + 300, cap: 54, lines: ['Когда привычного', 'становится недостаточно…'] }
      : { y: CY - 110, r: 112, wmY: CY + 98, wm: 56, stacked: false, capY: CY + 262, cap: 46, lines: ['Когда привычного становится недостаточно…'] };
    const cres = E.ioC(prog(t, 3.35, 4.7));
    const d = cres * L.r * 0.115;
    const mx = CX + Math.cos(-Math.PI / 4) * d, my = L.y + Math.sin(-Math.PI / 4) * d;
    // camera: slow push, then dive into the dark moon
    const dive = E.inC(prog(t, 7.15, 8.45));
    const z = (1 + 0.05 * E.ioS(prog(t, 0, 7.2))) * (1 + dive * 26);
    ctx.save();
    ctx.translate(mx, my); ctx.scale(z, z); ctx.translate(-mx, -my);
    GA = 1 - E.ioS(prog(t, 8.05, 8.55));
    dust(ctx, t, defaultCam(-1400), 70, 101, 0.55 * prog(t, 0.2, 2.5));
    drawMark(ctx, CX, L.y, L.r, {
      draw: E.ioC(prog(t, 0.55, 2.9)),
      glow: E.ioS(prog(t, 2.45, 4.1)),
      cres,
      rays: 0.55 * E.ioS(prog(t, 2.8, 4.4)) + 0.5 * Math.exp(-Math.pow((t - 4.05) / 0.35, 2)),
      rot: t * 0.018,
      bead: Math.exp(-Math.pow((t - 4.05) / 0.3, 2)) * prog(t, 3.3, 3.9),
      logo: E.ioS(prog(t, 4.3, 5.3)),
    });
    const wmA = 1 - E.ioS(prog(t, 6.95, 7.4));
    GA *= wmA;
    wordmark(ctx, CX, L.wmY, L.wm, prog(t, 4.35, 6.2), L.stacked);
    GA = 1 - E.ioS(prog(t, 8.05, 8.55));
    ctx.restore();
    caption(ctx, L.lines, CX, L.capY, t, 5.25, 6.95, { size: L.cap, weight: 400, align: 'center', color: COL.soft, stagger: 0.11, dur: 0.9 });
  }

  // Scene 2 — the idea (7.6–16.4 s)
  function scene2(ctx, t) {
    const A = E.ioS(prog(t, 8.05, 8.9)) * (1 - E.ioS(prog(t, 15.55, 16.0)));
    if (A <= 0) return;
    GA = A;
    const pe = E.outC(prog(t, 7.9, 10.5)), drift = E.ioS(prog(t, 7.9, 16.2));
    const cam = defaultCam(lerp(-2500, -1330, pe) + drift * 120);
    cam.x = PORT ? lerp(50, -50, drift) : lerp(120, -150, drift); cam.y = lerp(-40, 30, drift);
    dust(ctx, t, cam, 120, 202, A);
    const res = S * 1.3;
    let panels;
    if (!PORT) {
      panels = [
        { key: 'code', w: 860, h: 690, X: -820, Y: -110, Z: 620, yaw: 0.34, draw: drawCodePanel },
        { key: 'log', w: 780, h: 600, X: 860, Y: 90, Z: 520, yaw: -0.36, draw: drawLogPanel },
        { key: 'term', w: 1080, h: 620, X: -40, Y: -20, Z: 0, yaw: lerp(-0.17, -0.07, drift), draw: drawTerm2Panel },
      ];
    } else {
      panels = [
        { key: 'code', w: 820, h: 620, X: -300, Y: -930, Z: 640, yaw: 0.3, draw: drawCodePanel },
        { key: 'log', w: 760, h: 600, X: 320, Y: 560, Z: 560, yaw: -0.32, draw: drawLogPanel },
        { key: 'term', w: 900, h: 720, X: 0, Y: -240, Z: 0, yaw: lerp(-0.14, -0.05, drift), draw: drawTerm2Panel },
      ];
    }
    for (const p of panels) {
      let pb = panelBuffer('p2' + p.key, p.w, p.h, res, (c) => p.draw(c, p.w, p.h, t));
      const blurPx = Math.abs(p.Z) / 620 * 4.2;
      pb = blurred('p2b' + p.key, pb, blurPx);
      const depthA = p.Z > 0 ? 0.72 : 1;
      drawPanel3D(ctx, pb, cam, p.X, p.Y, p.Z, p.yaw, depthA);
    }
    lowerShade(ctx, A);
    const cl = capLayout();
    chapter(ctx, '02', 'ИДЕЯ', cl.x, cl.chY, t, 9.2, 15.3);
    caption(ctx, PORT ? ['Мы решили создать', 'нечто своё.'] : ['Мы решили создать нечто своё.'], cl.x, cl.y, t, 9.55, 15.25, { size: cl.size });
  }
  function capLayout() {
    return PORT ? { x: 84, y: 1660, chY: 1560, size: 66 } : { x: 120, y: 952, chY: 862, size: 60 };
  }
  function drawTerm2Panel(c, w, h, t) {
    windowChrome(c, w, h, 'lfs@eclipse: /mnt/lfs/sources');
    drawTerm(c, 24, 50, w - 48, h - 64, termState(TERM2, t), t, PORT ? 17 : 16.5, PORT ? 25.5 : 24.5);
  }
  function drawCodePanel(c, w, h, t) {
    windowChrome(c, w, h, 'build/stage1.sh — eclipse-build');
    c.save(); c.beginPath(); c.rect(0, 40, w, h - 40); c.clip();
    font(c, F.mono(400, 16), 0);
    const cw = c.measureText('M').width, lh = 24.5;
    const scroll = (t - 7.6) * 9;
    CODE.forEach((line, i) => {
      const y = 70 + i * lh - scroll;
      if (y < 40 || y > h + 20) return;
      c.fillStyle = COL.dim; c.textAlign = 'right'; c.fillText(String(i + 1), 46, y);
      c.textAlign = 'left';
      let x = 66;
      for (const [s, col] of hlShell(line)) { c.fillStyle = col; c.fillText(s, x, y); x += s.length * cw; }
    });
    c.restore();
  }
  function drawLogPanel(c, w, h, t) {
    windowChrome(c, w, h, 'make — coreutils');
    const lines = cuLines(400, 33);
    const lh = 23, n = Math.floor((h - 60) / lh);
    const start = Math.floor((t - 7.6) * 16);
    c.save(); c.beginPath(); c.rect(0, 40, w, h - 40); c.clip();
    font(c, F.mono(400, 15.5), 0);
    c.textAlign = 'left';
    for (let i = 0; i < n; i++) {
      let s = lines[(start + i) % lines.length], col = COL.out;
      if (s[0] === '§') { col = OUTCOL[s[1]]; s = s.slice(2); }
      c.fillStyle = col; c.fillText(s, 24, 66 + i * lh);
    }
    c.restore();
  }

  // transition 2→3: green scan-line that opens the next scene
  function scanTransition(ctx, t) {
    const a = prog(t, 15.5, 15.95), b = prog(t, 15.95, 16.6);
    if (a <= 0 || b >= 1) return;
    const len = VW * E.ioC(a);
    const off = (VH / 2) * E.ioC(b);
    const la = 1 - E.inQ(b);
    ctx.save();
    ctx.globalCompositeOperation = 'lighter';
    for (const y of off > 0 ? [CY - off, CY + off] : [CY]) {
      for (const [th, aa] of [[26, 0.05], [9, 0.16], [2.2, 0.9]]) {
        const g = ctx.createLinearGradient(CX - len / 2, 0, CX + len / 2, 0);
        g.addColorStop(0, ga(0)); g.addColorStop(0.5, th < 3 ? 'rgba(210,255,230,1)' : ga(1)); g.addColorStop(1, ga(0));
        al(ctx, aa * la); ctx.fillStyle = g;
        ctx.fillRect(CX - len / 2, y - th / 2, len, th);
      }
    }
    ctx.restore();
  }

  // Scene 3 — development (15.6–28.6 s)
  function scene3(ctx, t) {
    const A = 1 - E.ioS(prog(t, 27.55, 28.25));
    const open = E.ioC(prog(t, 15.95, 16.6));
    if (open <= 0 || A <= 0) return;
    ctx.save();
    if (open < 1) { const hh = (VH / 2) * open; ctx.beginPath(); ctx.rect(0, CY - hh, VW, hh * 2); ctx.clip(); }
    GA = A;
    const push = E.ioS(prog(t, 15.9, 28.3));
    const sc = 1.035 - 0.035 * (1 - push) + 0.025 * push;
    ctx.translate(CX, CY); ctx.scale(sc, sc); ctx.translate(-CX + lerp(14, -14, push), -CY);
    const cam = defaultCam(); cam.x = lerp(30, -30, push);
    dust(ctx, t, cam, 90, 303, A * 0.8);

    // giant outlined stage word in the background
    const words = [['BINUTILS', 15.6, 19.15], ['GCC', 19.15, 22.0], ['GLIBC', 22.0, 24.75], ['SYSTEM', 24.75, 28.6]];
    for (const [wd, a, b] of words) {
      const wA = win(t, a, b, 0.45, 0.45);
      if (wA <= 0) continue;
      const size = PORT ? 250 : 330;
      font(ctx, F.disp(800, size), size * 0.02);
      ctx.textAlign = 'right'; ctx.textBaseline = 'alphabetic';
      ctx.lineWidth = 1.4; ctx.strokeStyle = ga(1);
      al(ctx, (PORT ? 0.06 : 0.1) * wA);
      const dx = (t - a) * 18;
      ctx.strokeText(wd, (PORT ? VW + 40 : VW + 30) - dx, PORT ? 1450 : 1015);
    }

    // terminal panel (3D)
    const term = PORT ? { w: 940, h: 600, X: 0, Y: -500, yaw: lerp(-0.1, -0.03, push) }
                      : { w: 1000, h: 640, X: 345, Y: -70, yaw: lerp(-0.17, -0.07, push) };
    const st = termState(TERM3, t);
    const stage = STAGES.find((s) => !s.planned && t >= s.a && t < s.b) || STAGES[8];
    const title = t < 25.2 ? `lfs@eclipse — ${stage.n.toLowerCase()}` : '(lfs chroot) — system configuration';
    const pb = panelBuffer('p3term', term.w, term.h, S * 1.25, (c) => {
      windowChrome(c, term.w, term.h, title);
      drawTerm(c, 24, 50, term.w - 48, term.h - 64, st, t, 16, 24);
    });
    const tin = E.outC(prog(t, 15.9, 16.9));
    drawPanel3D(ctx, pb, cam, term.X + (1 - tin) * 80, term.Y, (1 - tin) * 300, term.yaw, tin);

    // pipeline
    if (PORT) pipeline(ctx, t, 84, 900, 56, 912);
    else pipeline(ctx, t, 120, 168, 60, 520);

    lowerShade(ctx, A, PORT ? 0.72 : 0.7);
    const cl = capLayout();
    chapter(ctx, '03', 'РАЗРАБОТКА', cl.x, cl.chY, t, 16.4, 27.5);
    const o = { size: cl.size };
    caption(ctx, ['Собственная система.'], cl.x, cl.y, t, 16.75, 19.75, o);
    caption(ctx, ['Собственный путь.'], cl.x, cl.y, t, 20.2, 23.55, o);
    caption(ctx, ['Собственное видение.'], cl.x, cl.y, t, 24.0, 27.45, o);
    ctx.restore();
  }

  function checkMark(ctx, x, y, s, col, a) {
    al(ctx, a); ctx.strokeStyle = col; ctx.lineWidth = 2; ctx.lineCap = 'round'; ctx.lineJoin = 'round';
    ctx.beginPath(); ctx.moveTo(x - s * 0.5, y); ctx.lineTo(x - s * 0.12, y + s * 0.38); ctx.lineTo(x + s * 0.55, y - s * 0.4); ctx.stroke();
  }

  function pipeline(ctx, t, x0, y0, rh, wdt) {
    // header
    const hA = E.outC(prog(t, 16.1, 16.9));
    text(ctx, 'LINUX FROM SCRATCH  ·  ECLIPSE BUILD', x0, y0 - 26, F.mono(500, 13.5), COL.green, hA, 'left', 3);
    al(ctx, hA * 0.35); ctx.fillStyle = COL.green; ctx.fillRect(x0, y0 - 12, wdt * hA, 1);
    STAGES.forEach((s, i) => {
      const y = y0 + 14 + i * rh;
      const rA = E.outC(prog(t, 16.2 + i * 0.07, 16.9 + i * 0.07));
      if (rA <= 0) return;
      const dx = (1 - rA) * -24;
      const done = !s.planned && t >= s.b, active = !s.planned && t >= s.a && t < s.b;
      const nx = x0 + 9 + dx, ny = y + 15;
      // rail
      if (i < STAGES.length - 1) {
        const nextDone = !STAGES[i + 1].planned && t >= STAGES[i + 1].a;
        al(ctx, rA * (done && nextDone ? 0.8 : 0.22));
        ctx.fillStyle = done && nextDone ? COL.green : COL.dim;
        if (STAGES[i + 1].planned) { for (let k = 0; k < rh - 22; k += 7) ctx.fillRect(nx - 0.75, ny + 11 + k, 1.5, 3.5); }
        else ctx.fillRect(nx - 0.75, ny + 11, 1.5, rh - 22);
      }
      // node
      if (done) {
        al(ctx, rA); ctx.fillStyle = COL.green; ctx.beginPath(); ctx.arc(nx, ny, 9, 0, TAU); ctx.fill();
        checkMark(ctx, nx, ny, 9, '#04140B', rA);
      } else if (active) {
        const pulse = 0.5 + 0.5 * Math.sin(t * 7);
        const gg = ctx.createRadialGradient(nx, ny, 0, nx, ny, 26);
        gg.addColorStop(0, ga(0.45)); gg.addColorStop(1, ga(0));
        al(ctx, rA * (0.6 + 0.4 * pulse)); ctx.fillStyle = gg; ctx.beginPath(); ctx.arc(nx, ny, 26, 0, TAU); ctx.fill();
        al(ctx, rA); ctx.strokeStyle = COL.green; ctx.lineWidth = 2;
        ctx.beginPath(); ctx.arc(nx, ny, 9, t * 6, t * 6 + TAU * 0.72); ctx.stroke();
        ctx.fillStyle = COL.green; ctx.beginPath(); ctx.arc(nx, ny, 3.2, 0, TAU); ctx.fill();
      } else {
        al(ctx, rA * (s.planned ? 0.75 : 0.6)); ctx.strokeStyle = s.planned ? COL.gray : COL.dim; ctx.lineWidth = 1.5;
        if (s.planned) ctx.setLineDash([3, 3.5]);
        ctx.beginPath(); ctx.arc(nx, ny, 8.5, 0, TAU); ctx.stroke(); ctx.setLineDash([]);
      }
      const tx = x0 + 40 + dx;
      text(ctx, String(i + 1).padStart(2, '0'), tx, ny + 6, F.mono(500, 13), active ? COL.green : COL.dim, rA, 'left', 1);
      const nameCol = done || active ? COL.white : s.planned ? COL.gray : '#6E7A73';
      text(ctx, s.n, tx + 36, ny + 1, F.ui(600, PORT ? 21 : 20), nameCol, rA, 'left', 0);
      text(ctx, s.d, tx + 36, ny + 22, F.ui(400, 14), active ? COL.soft : COL.dim, rA, 'left', 0.2);
      const rx = x0 + wdt + dx;
      if (done) text(ctx, 'готово', rx, ny + 5, F.mono(500, 13.5), COL.green, rA * 0.9, 'right', 1);
      else if (active) {
        const p = E.ioS(prog(t, s.a, s.b));
        text(ctx, `${Math.floor(p * 100)}%`, rx, ny + 5, F.mono(600, 15), COL.green, rA, 'right', 0);
        const bw = wdt - 36 - 40;
        al(ctx, rA * 0.25); ctx.fillStyle = COL.green; ctx.fillRect(tx + 36, ny + 31, bw, 2);
        al(ctx, rA); ctx.fillRect(tx + 36, ny + 31, bw * p, 2);
      } else if (s.planned) {
        const pw = tw(ctx, 'ЗАПЛАНИРОВАНО', F.mono(500, 11.5), 1.5) + 18;
        al(ctx, rA * 0.8); ctx.strokeStyle = COL.gray; ctx.lineWidth = 1; ctx.setLineDash([3, 3]);
        ctx.beginPath(); ctx.roundRect(rx - pw, ny - 11, pw, 22, 11); ctx.stroke(); ctx.setLineDash([]);
        text(ctx, 'ЗАПЛАНИРОВАНО', rx - pw / 2, ny + 4.5, F.mono(500, 11.5), COL.gray, rA, 'center', 1.5);
      } else text(ctx, 'в очереди', rx, ny + 5, F.mono(400, 13), COL.dim, rA * 0.8, 'right', 0.5);
    });
  }

  // Scene 4 — the team (27.4–36.6 s)
  const COMMITS = [
    ['lfs: скрипты второго прохода тулчейна', 'a3f9c1e', 0, '2 ч'],
    ['branding: обои и экран загрузки — черновик', '7be0d42', 1, '3 ч'],
    ['config: системные настройки по умолчанию', 'e52d07b', 0, '5 ч'],
    ['docs: руководство по сборке', '19c4aa8', 2, '7 ч'],
    ['build: проверка контрольных сумм исходников', 'c08f1a3', 0, '9 ч'],
  ];
  function identicon(ctx, x, y, r, seed, a) {
    if (a <= 0) return;
    const rr = mulberry32(seed * 977 + 3);
    const cols = ['#3BE68A', '#7FF0B5', '#2BC4A0', '#B4FFD5', '#4FD67A', '#9BE3C8', '#36D69A', '#C8F5DC', '#5EEAA0'];
    ctx.save();
    al(ctx, a);
    ctx.beginPath(); ctx.arc(x, y, r, 0, TAU); ctx.clip();
    ctx.fillStyle = '#101814'; ctx.fillRect(x - r, y - r, 2 * r, 2 * r);
    const cell = (2 * r * 0.72) / 5, ox = x - 2.5 * cell, oy = y - 2.5 * cell;
    ctx.fillStyle = cols[seed % cols.length];
    for (let j = 0; j < 5; j++) for (let i = 0; i < 3; i++) if (rr() > 0.48) {
      ctx.fillRect(ox + i * cell, oy + j * cell, cell + 0.4, cell + 0.4);
      ctx.fillRect(ox + (4 - i) * cell, oy + j * cell, cell + 0.4, cell + 0.4);
    }
    ctx.restore();
    al(ctx, a * 0.6); ctx.strokeStyle = COL.green; ctx.lineWidth = 1.2;
    ctx.beginPath(); ctx.arc(x, y, r, 0, TAU); ctx.stroke();
  }
  function card(ctx, x, y, w, h, a) {
    al(ctx, a);
    ctx.fillStyle = 'rgba(13,18,16,0.92)';
    ctx.beginPath(); ctx.roundRect(x, y, w, h, 12); ctx.fill();
    al(ctx, a * 0.9); ctx.strokeStyle = 'rgba(120,200,155,0.24)'; ctx.lineWidth = 1; ctx.stroke();
  }
  function scene4(ctx, t) {
    const A = E.ioS(prog(t, 27.75, 28.55)) * (1 - E.ioS(prog(t, 35.6, 36.3)));
    if (A <= 0) return;
    GA = A;
    const drift = E.ioS(prog(t, 27.5, 36.4));
    ctx.save();
    const sc = 1 + 0.03 * drift;
    ctx.translate(CX, CY); ctx.scale(sc, sc); ctx.translate(-CX, -CY);
    const cam = defaultCam(); cam.x = lerp(-40, 40, drift);
    dust(ctx, t, cam, 90, 404, A * 0.8);

    const RX = PORT ? CX : 590, RY = PORT ? 560 : 468, RR = PORT ? 236 : 250;
    const node = (i) => { const an = -Math.PI / 2 + (i * TAU) / 9 + drift * 0.18; return [RX + Math.cos(an) * RR, RY + Math.sin(an) * RR]; };
    // halo
    const hg = ctx.createRadialGradient(RX, RY, RR * 0.2, RX, RY, RR * 1.6);
    hg.addColorStop(0, ga(0.07)); hg.addColorStop(1, ga(0));
    al(ctx, 1); ctx.fillStyle = hg; ctx.beginPath(); ctx.arc(RX, RY, RR * 1.6, 0, TAU); ctx.fill();
    // orbit ring
    const ringP = E.ioC(prog(t, 27.9, 29.1));
    al(ctx, 0.5); ctx.strokeStyle = COL.green; ctx.lineWidth = 1.2;
    ctx.beginPath(); ctx.arc(RX, RY, RR, -Math.PI / 2, -Math.PI / 2 + TAU * ringP); ctx.stroke();
    al(ctx, 0.12); ctx.lineWidth = 8; ctx.stroke();
    // chords {9/2} & {9/3}
    const chP = E.ioS(prog(t, 29.0, 30.4));
    if (chP > 0) {
      ctx.lineWidth = 1;
      for (const step of [2, 3]) for (let i = 0; i < 9; i++) {
        const [x1, y1] = node(i), [x2, y2] = node((i + step) % 9);
        al(ctx, chP * (step === 2 ? 0.2 : 0.12)); ctx.strokeStyle = COL.green;
        ctx.beginPath(); ctx.moveTo(x1, y1); ctx.lineTo(lerp(x1, x2, chP), lerp(y1, y2, chP)); ctx.stroke();
      }
    }
    // pulses travelling between members
    const glowAt = new Array(9).fill(0);
    ctx.globalCompositeOperation = 'lighter';
    for (let k = 0; k < 40; k++) {
      const t0 = 29.6 + k * 0.17, dur = 0.85;
      const p = (t - t0) / dur;
      const i = Math.floor(hash(k * 5.3) * 9), step = [1, 2, 3, 4][Math.floor(hash(k * 2.1) * 4)];
      const j = (i + (hash(k * 9.1) > 0.5 ? step : 9 - step)) % 9;
      if (p >= 1 && p < 1.6) glowAt[j] = Math.max(glowAt[j], 1 - (p - 1) / 0.6);
      if (p <= 0 || p >= 1) continue;
      const [x1, y1] = node(i), [x2, y2] = node(j);
      const e = E.ioS(p);
      for (let q = 0; q < 6; q++) {
        const pp = clamp(e - q * 0.025);
        const px = lerp(x1, x2, pp), py = lerp(y1, y2, pp);
        al(ctx, (1 - q / 6) * 0.9 * Math.sin(p * Math.PI));
        ctx.fillStyle = q === 0 ? COL.greenHi : COL.green;
        ctx.beginPath(); ctx.arc(px, py, q === 0 ? 3.2 : 2.4 - q * 0.3, 0, TAU); ctx.fill();
      }
    }
    ctx.globalCompositeOperation = 'source-over';
    // member nodes
    let count = 0;
    for (let i = 0; i < 9; i++) {
      const ap = prog(t, 28.25 + i * 0.11, 28.85 + i * 0.11);
      if (ap > 0) count = i + 1;
      const s = E.outBack(ap);
      const [x, y] = node(i);
      if (glowAt[i] > 0) {
        const gg = ctx.createRadialGradient(x, y, 0, x, y, 70);
        gg.addColorStop(0, ga(0.35 * glowAt[i])); gg.addColorStop(1, ga(0));
        al(ctx, 1); ctx.fillStyle = gg; ctx.beginPath(); ctx.arc(x, y, 70, 0, TAU); ctx.fill();
      }
      al(ctx, ap); ctx.fillStyle = COL.bg; ctx.beginPath(); ctx.arc(x, y, 34 * s + 5, 0, TAU); ctx.fill();
      identicon(ctx, x, y, 31 * s, i + 1, ap);
    }
    // centre counter
    const cA = E.outC(prog(t, 28.3, 29.0));
    text(ctx, String(count), RX, RY + 34, F.disp(300, 124), COL.white, cA, 'center', -2);
    text(ctx, 'УЧАСТНИКОВ', RX, RY + 72, F.mono(500, 14), COL.green, cA, 'center', 5);

    // GitHub-style cards
    const cx0 = PORT ? 70 : 1010, cw = PORT ? 940 : 790;
    const Y = PORT ? { repo: 900, com: 1048, pr: 1306, dis: 1414, comRows: 4 } : { repo: 140, com: 310, pr: 590, dis: 704, comRows: 5 };
    const cin = (a) => { const p = E.outC(prog(t, a, a + 0.8)); return [p, (1 - p) * 36]; };
    // repo header
    let [p, dy] = cin(28.6);
    if (p > 0) {
      const y = Y.repo + dy, h = 132;
      card(ctx, cx0, y, cw, h, p);
      text(ctx, 'GITHUB  ·  ОФИЦИАЛЬНЫЙ РЕПОЗИТОРИЙ', cx0 + 28, y + 34, F.mono(500, 12.5), COL.green, p, 'left', 2.5);
      // custom repo glyph (book)
      al(ctx, p); ctx.strokeStyle = COL.soft; ctx.lineWidth = 1.6;
      ctx.beginPath(); ctx.roundRect(cx0 + 28, y + 52, 18, 23, 3); ctx.stroke();
      ctx.beginPath(); ctx.moveTo(cx0 + 33, y + 52); ctx.lineTo(cx0 + 33, y + 75); ctx.stroke();
      text(ctx, 'Eclipse Linux', cx0 + 60, y + 72, F.ui(700, 26), COL.white, p, 'left', -0.2);
      const tabs = ['Code', 'Issues', 'Pull requests', 'Discussions'];
      let tx = cx0 + 28;
      tabs.forEach((tb, k) => {
        const f = F.ui(500, 14.5);
        const wdt = tw(ctx, tb, f);
        text(ctx, tb, tx, y + 112, f, k === 0 ? COL.white : COL.gray, p);
        if (k === 0) { al(ctx, p); ctx.fillStyle = COL.green; ctx.fillRect(tx, y + 122, wdt, 2); }
        tx += wdt + 28;
      });
      text(ctx, '9 участников  ·  main', cx0 + cw - 28, y + 112, F.mono(400, 13.5), COL.gray, p, 'right', 0.5);
    }
    // commits
    [p, dy] = cin(29.25);
    if (p > 0) {
      const y = Y.com + dy, rows = Y.comRows, rh = 46, h = 50 + rows * rh;
      card(ctx, cx0, y, cw, h, p);
      text(ctx, 'Коммиты  ·  main', cx0 + 28, y + 32, F.ui(600, 15), COL.soft, p);
      for (let r = 0; r < rows; r++) {
        const ra = E.outC(prog(t, 29.6 + r * 0.22, 30.2 + r * 0.22)) * p;
        if (ra <= 0) continue;
        const [msg, hsh, lane, ago] = COMMITS[r];
        const ry = y + 70 + r * rh;
        // graph
        const gx = cx0 + 36;
        al(ctx, ra * 0.6); ctx.strokeStyle = COL.green; ctx.lineWidth = 2;
        ctx.beginPath(); ctx.moveTo(gx, ry - rh / 2); ctx.lineTo(gx, ry + rh / 2); ctx.stroke();
        if (lane > 0) {
          const lx = gx + lane * 16;
          ctx.strokeStyle = lane === 1 ? '#7FF0B5' : '#2BC4A0';
          ctx.beginPath(); ctx.moveTo(gx, ry + rh / 2); ctx.bezierCurveTo(gx, ry + 6, lx, ry + 14, lx, ry); ctx.lineTo(lx, ry - rh / 2 + 6);
          ctx.bezierCurveTo(lx, ry - rh / 2, gx, ry - rh / 2 + 4, gx, ry - rh / 2 - 6); ctx.stroke();
        }
        const dotx = gx + lane * 16;
        al(ctx, ra); ctx.fillStyle = COL.bg; ctx.beginPath(); ctx.arc(dotx, ry, 6, 0, TAU); ctx.fill();
        ctx.strokeStyle = lane === 0 ? COL.green : lane === 1 ? '#7FF0B5' : '#2BC4A0'; ctx.lineWidth = 2.2; ctx.stroke();
        identicon(ctx, cx0 + 100, ry, 13, [3, 6, 1, 8, 4][r], ra);
        const mf = F.ui(500, PORT ? 15.5 : 16);
        text(ctx, msg, cx0 + 126, ry + 5.5, mf, COL.white, ra);
        text(ctx, hsh, cx0 + cw - 92, ry + 5, F.mono(400, 13.5), COL.green, ra, 'right');
        text(ctx, ago, cx0 + cw - 28, ry + 5, F.mono(400, 13.5), COL.dim, ra, 'right');
      }
    }
    // pull request
    [p, dy] = cin(30.5);
    if (p > 0) {
      const y = Y.pr + dy, h = 92;
      card(ctx, cx0, y, cw, h, p);
      const merged = prog(t, 32.6, 33.0);
      // merge glyph
      const gx = cx0 + 38, gy = y + 46;
      al(ctx, p); ctx.strokeStyle = merged > 0.5 ? COL.greenHi : COL.green; ctx.lineWidth = 2;
      ctx.beginPath(); ctx.arc(gx - 7, gy - 12, 4, 0, TAU); ctx.stroke();
      ctx.beginPath(); ctx.arc(gx - 7, gy + 12, 4, 0, TAU); ctx.stroke();
      ctx.beginPath(); ctx.arc(gx + 9, gy + 2, 4, 0, TAU); ctx.stroke();
      ctx.beginPath(); ctx.moveTo(gx - 7, gy - 8); ctx.lineTo(gx - 7, gy + 8); ctx.moveTo(gx - 7, gy - 8); ctx.quadraticCurveTo(gx - 7, gy + 2, gx + 5, gy + 2); ctx.stroke();
      text(ctx, '#27', cx0 + 70, y + 40, F.mono(500, 15), COL.gray, p);
      text(ctx, PORT ? 'Брендинг: обои и экран загрузки' : 'Брендинг: концепт обоев и экрана загрузки', cx0 + 112, y + 40, F.ui(600, 17), COL.white, p);
      text(ctx, 'ревью: 2 одобрения  ·  обсуждение в 6 комментариях', cx0 + 70, y + 68, F.ui(400, 14), COL.gray, p);
      // status pill
      const lbl = merged > 0.5 ? 'MERGED' : 'OPEN';
      const pw = 96, px = cx0 + cw - 28 - pw, py = y + 30;
      const pulse = Math.exp(-Math.pow((t - 32.85) / 0.25, 2));
      if (pulse > 0.01) {
        const gg = ctx.createRadialGradient(px + pw / 2, py + 14, 0, px + pw / 2, py + 14, 90);
        gg.addColorStop(0, ga(0.4 * pulse)); gg.addColorStop(1, ga(0));
        al(ctx, p); ctx.fillStyle = gg; ctx.fillRect(px - 60, py - 60, pw + 120, 150);
      }
      al(ctx, p); ctx.beginPath(); ctx.roundRect(px, py, pw, 28, 14);
      if (merged > 0.5) { ctx.fillStyle = COL.green; ctx.fill(); } else { ctx.strokeStyle = COL.green; ctx.lineWidth = 1.2; ctx.stroke(); }
      text(ctx, lbl, px + pw / 2, py + 19, F.mono(700, 12.5), merged > 0.5 ? '#04140B' : COL.green, p, 'center', 2);
    }
    // discussion
    [p, dy] = cin(31.3);
    if (p > 0) {
      const y = Y.dis + dy, h = 92;
      card(ctx, cx0, y, cw, h, p);
      const bx = cx0 + 26, by = y + 30;
      al(ctx, p); ctx.strokeStyle = COL.green; ctx.lineWidth = 1.8;
      ctx.beginPath(); ctx.roundRect(bx, by, 26, 19, 5); ctx.stroke();
      ctx.beginPath(); ctx.moveTo(bx + 7, by + 19); ctx.lineTo(bx + 5, by + 26); ctx.lineTo(bx + 13, by + 19); ctx.stroke();
      text(ctx, PORT ? 'Обсуждение: формат пакетов .ecx' : 'Обсуждение: формат пакетов .ecx — черновик спецификации', cx0 + 70, y + 40, F.ui(600, 17), COL.white, p);
      text(ctx, 'идея для будущих версий  ·  открыто', cx0 + 70, y + 68, F.ui(400, 14), COL.gray, p);
      for (let k = 0; k < 4; k++) { const ax = cx0 + cw - 44 - k * 30; al(ctx, p); ctx.fillStyle = '#0D1210'; ctx.beginPath(); ctx.arc(ax, y + 46, 16, 0, TAU); ctx.fill(); identicon(ctx, ax, y + 46, 13, [2, 5, 7, 9][k], p); }
    }
    ctx.restore();

    lowerShade(ctx, A, PORT ? 0.76 : 0.74);
    const cl = capLayout();
    chapter(ctx, '04', 'КОМАНДА', cl.x, cl.chY, t, 28.6, 35.5);
    caption(ctx, PORT ? ['Создаётся командой', 'энтузиастов.'] : ['Создаётся командой энтузиастов.'], cl.x, cl.y, t, 29.2, 35.45, { size: cl.size });
  }

  // Scene 5 — the future (35.4–46.2 s): concept visualisations only
  const DW = 1280, DH = 720;
  function drawDesktopFull(c, t) {
    // wallpaper
    const bg = c.createLinearGradient(0, 0, DW, DH);
    bg.addColorStop(0, '#040806'); bg.addColorStop(0.6, '#07110C'); bg.addColorStop(1, '#0B1912');
    c.fillStyle = bg; c.fillRect(0, 0, DW, DH);
    const wx = 930, wy = 340, wr = 150;
    const hz = c.createRadialGradient(wx, wy, wr * 0.9, wx, wy, wr * 3);
    hz.addColorStop(0, ga(0.28)); hz.addColorStop(0.25, ga(0.07)); hz.addColorStop(1, ga(0));
    c.fillStyle = hz; c.fillRect(0, 0, DW, DH);
    c.strokeStyle = ga(0.08); c.lineWidth = 1;
    for (let k = 1; k <= 5; k++) { c.beginPath(); c.arc(wx, wy, wr * (1 + k * 0.42), 0, TAU); c.stroke(); }
    const pb = markCore(wr, 1, 1, c.getTransform().a);
    c.drawImage(pb.img, wx - pb.w / 2, wy - pb.h / 2, pb.w, pb.h);
    // top bar
    c.fillStyle = 'rgba(0,0,0,0.86)'; c.fillRect(0, 0, DW, 30);
    font(c, F.ui(600, 13.5), 0); c.fillStyle = COL.white; c.textBaseline = 'middle';
    c.textAlign = 'left'; c.fillText('Обзор', 16, 16);
    c.textAlign = 'center'; c.fillText('ср 10 дек  10:00', DW / 2, 16);
    // tray glyphs
    c.strokeStyle = COL.white; c.fillStyle = COL.white; c.lineWidth = 1.6;
    c.beginPath(); c.moveTo(DW - 96, 21); c.lineTo(DW - 88, 10); c.lineTo(DW - 80, 21); c.closePath(); c.fill();
    c.beginPath(); c.moveTo(DW - 66, 13); c.lineTo(DW - 62, 13); c.lineTo(DW - 57, 9); c.lineTo(DW - 57, 23); c.lineTo(DW - 62, 19); c.lineTo(DW - 66, 19); c.closePath(); c.fill();
    c.beginPath(); c.roundRect(DW - 42, 10, 22, 12, 3); c.stroke(); c.fillRect(DW - 40, 12, 14, 8); c.fillRect(DW - 19, 14, 2, 4);
    // dash
    const dw = 440, dh = 66, dx = DW / 2 - dw / 2, dy = DH - 84;
    c.fillStyle = 'rgba(28,36,32,0.78)'; c.beginPath(); c.roundRect(dx, dy, dw, dh, 20); c.fill();
    c.strokeStyle = 'rgba(160,220,185,0.16)'; c.lineWidth = 1; c.stroke();
    for (let i = 0; i < 6; i++) appIcon(c, dx + 22 + i * 68 + 23, dy + dh / 2, i);
    // "concept" corner tag inside the screen
    font(c, F.mono(600, 11), 2); c.textAlign = 'right'; c.fillStyle = ga(0.75); c.fillText('CONCEPT', DW - 18, 48);
    // installer window
    const ip = E.outC(prog(t, 40.0, 40.8));
    if (ip > 0) {
      c.save();
      c.globalAlpha = ip;
      const iw = 760, ih = 450, ix = DW / 2 - iw / 2 - 60, iy = 120 + (1 - ip) * 24;
      c.translate(ix + iw / 2, iy + ih / 2); c.scale(0.94 + 0.06 * ip, 0.94 + 0.06 * ip); c.translate(-(ix + iw / 2), -(iy + ih / 2));
      c.shadowColor = 'rgba(0,0,0,0.7)'; c.shadowBlur = 60 * c.getTransform().a; c.shadowOffsetY = 20 * c.getTransform().a;
      c.fillStyle = '#101613'; c.beginPath(); c.roundRect(ix, iy, iw, ih, 14); c.fill();
      c.shadowBlur = 0; c.shadowOffsetY = 0;
      c.strokeStyle = 'rgba(160,220,185,0.22)'; c.lineWidth = 1; c.stroke();
      // header bar
      font(c, F.ui(700, 14), 0); c.fillStyle = COL.white; c.textAlign = 'center'; c.textBaseline = 'middle';
      c.fillText('Установка Eclipse Linux', ix + iw / 2 + 95, iy + 24);
      c.fillStyle = 'rgba(255,255,255,0.06)'; c.fillRect(ix, iy + 47, iw, 1);
      // sidebar
      c.fillStyle = '#0B100E'; c.beginPath(); c.roundRect(ix, iy, 190, ih, [14, 0, 0, 14]); c.fill();
      const steps = ['Добро пожаловать', 'Расположение', 'Клавиатура', 'Разметка', 'Пользователи', 'Сводка', 'Установка', 'Завершение'];
      steps.forEach((s, k) => {
        const sy = iy + 64 + k * 40;
        if (k === 0) { c.fillStyle = ga(0.14); c.beginPath(); c.roundRect(ix + 10, sy - 14, 170, 30, 7); c.fill(); c.fillStyle = COL.green; c.fillRect(ix + 10, sy - 9, 3, 20); }
        font(c, F.ui(k === 0 ? 600 : 400, 13.5), 0); c.textAlign = 'left'; c.fillStyle = k === 0 ? COL.white : COL.gray;
        c.fillText(s, ix + 26, sy + 1);
      });
      // content
      const cx2 = ix + 190 + (iw - 190) / 2;
      const mk = markCore(36, 1, 1, c.getTransform().a);
      c.drawImage(mk.img, cx2 - mk.w / 2, iy + 135 - mk.h / 2, mk.w, mk.h);
      font(c, F.disp(600, 26), -0.3); c.fillStyle = COL.white; c.textAlign = 'center';
      c.fillText('Добро пожаловать', cx2, iy + 215);
      font(c, F.ui(400, 14), 0); c.fillStyle = COL.gray;
      c.fillText('Установщик Eclipse Linux · концепт интерфейса', cx2, iy + 245);
      c.fillStyle = '#18211D'; c.beginPath(); c.roundRect(cx2 - 130, iy + 280, 260, 38, 8); c.fill();
      c.strokeStyle = 'rgba(160,220,185,0.2)'; c.stroke();
      font(c, F.ui(500, 14), 0); c.fillStyle = COL.white; c.textAlign = 'left'; c.fillText('Русский', cx2 - 114, iy + 300);
      c.strokeStyle = COL.gray; c.lineWidth = 1.5; c.beginPath(); c.moveTo(cx2 + 104, iy + 296); c.lineTo(cx2 + 110, iy + 302); c.lineTo(cx2 + 116, iy + 296); c.stroke();
      // buttons
      const by = iy + ih - 58;
      c.strokeStyle = 'rgba(160,220,185,0.25)'; c.beginPath(); c.roundRect(ix + iw - 236, by, 100, 36, 8); c.stroke();
      font(c, F.ui(600, 14), 0); c.textAlign = 'center'; c.fillStyle = COL.soft; c.fillText('Назад', ix + iw - 186, by + 19);
      c.fillStyle = COL.green; c.beginPath(); c.roundRect(ix + iw - 124, by, 100, 36, 8); c.fill();
      c.fillStyle = '#04140B'; c.fillText('Далее', ix + iw - 74, by + 19);
      c.restore();
    }
  }
  function appIcon(c, x, y, i) {
    c.save();
    c.fillStyle = ['#18231E', '#1D2A24', '#16201B', '#1F2B25', '#1A2520', '#1C2722'][i];
    c.beginPath(); c.roundRect(x - 23, y - 23, 46, 46, 12); c.fill();
    c.strokeStyle = 'rgba(160,230,190,0.18)'; c.lineWidth = 1; c.stroke();
    c.strokeStyle = COL.green; c.fillStyle = COL.green; c.lineWidth = 2; c.lineCap = 'round'; c.lineJoin = 'round';
    switch (i) {
      case 0: c.beginPath(); c.moveTo(x - 10, y - 7); c.lineTo(x - 3, y); c.lineTo(x - 10, y + 7); c.stroke(); c.fillRect(x, y + 6, 11, 2); break; // terminal
      case 1: c.beginPath(); c.moveTo(x - 12, y - 8); c.lineTo(x - 4, y - 8); c.lineTo(x - 1, y - 5); c.lineTo(x + 12, y - 5); c.lineTo(x + 12, y + 9); c.lineTo(x - 12, y + 9); c.closePath(); c.stroke(); break; // files
      case 2: c.beginPath(); c.arc(x, y, 11, 0, TAU); c.stroke(); c.beginPath(); c.ellipse(x, y, 5, 11, 0, 0, TAU); c.stroke(); c.beginPath(); c.moveTo(x - 11, y); c.lineTo(x + 11, y); c.stroke(); break; // web
      case 3: for (let k = 0; k < 8; k++) { const an = (k * TAU) / 8; c.beginPath(); c.moveTo(x + Math.cos(an) * 7, y + Math.sin(an) * 7); c.lineTo(x + Math.cos(an) * 11, y + Math.sin(an) * 11); c.stroke(); } c.beginPath(); c.arc(x, y, 6, 0, TAU); c.stroke(); break; // settings
      case 4: c.strokeRect(x - 9, y - 11, 18, 22); c.fillRect(x - 5, y - 5, 10, 1.6); c.fillRect(x - 5, y, 10, 1.6); c.fillRect(x - 5, y + 5, 7, 1.6); break; // editor
      default: c.beginPath(); c.moveTo(x - 10, y - 4); c.lineTo(x + 10, y - 4); c.lineTo(x + 8, y + 11); c.lineTo(x - 8, y + 11); c.closePath(); c.stroke(); c.beginPath(); c.arc(x, y - 5, 5, Math.PI, 0); c.stroke(); // software
    }
    c.restore();
  }
  function drawDesktopWire(c, t) {
    c.fillStyle = 'rgba(4,10,7,0.9)'; c.fillRect(0, 0, DW, DH);
    c.strokeStyle = ga(0.08); c.lineWidth = 1;
    for (let x = 0; x <= DW; x += 40) { c.beginPath(); c.moveTo(x, 0); c.lineTo(x, DH); c.stroke(); }
    for (let y = 0; y <= DH; y += 40) { c.beginPath(); c.moveTo(0, y); c.lineTo(DW, y); c.stroke(); }
    c.strokeStyle = ga(0.75); c.lineWidth = 1.2;
    c.strokeRect(1, 1, DW - 2, DH - 2);
    c.strokeRect(1, 1, DW - 2, 29);
    c.beginPath(); c.roundRect(DW / 2 - 220, DH - 84, 440, 66, 20); c.stroke();
    for (let i = 0; i < 6; i++) { c.beginPath(); c.roundRect(DW / 2 - 220 + 22 + i * 68, DH - 84 + 10, 46, 46, 12); c.stroke(); }
    c.beginPath(); c.arc(930, 340, 150, 0, TAU); c.stroke();
    c.setLineDash([6, 6]);
    c.beginPath(); c.roundRect(DW / 2 - 440, 120, 760, 450, 14); c.stroke();
    c.beginPath(); c.moveTo(DW / 2 - 250, 120); c.lineTo(DW / 2 - 250, 570); c.stroke();
    c.setLineDash([]);
    font(c, F.mono(500, 12), 1.5); c.fillStyle = ga(0.9); c.textAlign = 'left'; c.textBaseline = 'alphabetic';
    c.fillText('TOP BAR · 30', 12, 52);
    c.fillText('WALLPAPER · ECLIPSE', 1010, 520);
    c.fillText('DASH', DW / 2 - 220, DH - 94);
    c.fillText('INSTALLER · CALAMARES (ПЛАН)', DW / 2 - 434, 112);
    c.textAlign = 'right'; c.fillText('1280 × 720', DW - 12, DH - 12);
  }
  function scene5(ctx, t) {
    const A = E.ioS(prog(t, 35.75, 36.6)) * (1 - E.ioS(prog(t, 45.1, 45.85)));
    if (A <= 0) return;
    GA = A;
    const dr = E.ioS(prog(t, 35.6, 45.9));
    const exit = E.inC(prog(t, 44.9, 45.9));
    const cam = PORT ? defaultCam(lerp(-2350, -1950, dr) - exit * 600) : defaultCam(lerp(-2000, -1520, dr) - exit * 600);
    cam.x = lerp(-60, 40, dr);
    dust(ctx, t, cam, 110, 505, A);
    const scr = PORT ? { X: 0, Y: -430, yaw: lerp(-0.2, -0.07, dr) } : { X: 250, Y: -100, yaw: lerp(-0.27, -0.11, dr) };
    const wire = E.ioS(prog(t, 36.05, 37.7)), fill = E.ioS(prog(t, 38.0, 39.4));
    const pb = panelBuffer('p5', DW, DH, S * (PORT ? 0.9 : 1.05), (c) => {
      // fill sweep reveals the rendered concept over the blueprint
      if (fill < 1) {
        c.save(); c.beginPath(); c.rect(0, 0, DW * wire, DH); c.clip();
        drawDesktopWire(c, t);
        c.restore();
      }
      if (fill > 0) {
        c.save(); c.beginPath(); c.rect(0, 0, DW * fill, DH); c.clip();
        drawDesktopFull(c, t);
        c.restore();
      }
      // scanning beam
      for (const [p, on] of [[wire, wire > 0 && wire < 1], [fill, fill > 0 && fill < 1]]) {
        if (!on) continue;
        const x = DW * p;
        const g = c.createLinearGradient(x - 60, 0, x + 2, 0);
        g.addColorStop(0, ga(0)); g.addColorStop(1, ga(0.55));
        c.fillStyle = g; c.fillRect(x - 60, 0, 62, DH);
        c.fillStyle = 'rgba(210,255,230,0.95)'; c.fillRect(x - 1, 0, 2, DH);
      }
      // persistent faint blueprint over the finished concept
      if (fill > 0) { c.globalAlpha = 0.12 * fill; c.strokeStyle = ga(1); c.lineWidth = 1; c.strokeRect(1, 1, DW - 2, DH - 2); c.globalAlpha = 1; }
    });
    const appear = E.outC(prog(t, 35.8, 36.8));
    drawPanel3D(ctx, pb, cam, scr.X, scr.Y, 0, scr.yaw, appear, 64);
    // screen edge glow
    const tl = panelPoint(cam, scr.X, scr.Y, 0, scr.yaw, -DW / 2, -DH / 2), tr = panelPoint(cam, scr.X, scr.Y, 0, scr.yaw, DW / 2, -DH / 2);
    const bl = panelPoint(cam, scr.X, scr.Y, 0, scr.yaw, -DW / 2, DH / 2), br = panelPoint(cam, scr.X, scr.Y, 0, scr.yaw, DW / 2, DH / 2);
    al(ctx, appear * 0.55); ctx.strokeStyle = ga(0.6); ctx.lineWidth = 1;
    ctx.beginPath(); ctx.moveTo(tl.x, tl.y); ctx.lineTo(tr.x, tr.y); ctx.lineTo(br.x, br.y); ctx.lineTo(bl.x, bl.y); ctx.closePath(); ctx.stroke();
    // concept disclaimer under the screen
    const dA = E.outC(prog(t, 37.0, 37.9));
    text(ctx, 'Концепт-визуализация. Интерфейс в разработке и может измениться.', PORT ? CX : br.x, (PORT ? Math.max(bl.y, br.y) + 40 : br.y + 34), F.mono(400, PORT ? 13.5 : 14), COL.gray, dA, PORT ? 'center' : 'right', 0.3);
    // roadmap column
    const R = PORT ? { x: 84, y: 1060, w: 912 } : { x: 120, y: 262, w: 420 };
    const tagA = E.outC(prog(t, 36.4, 37.2));
    const tag = 'КОНЦЕПТ  ·  НЕ ФИНАЛЬНЫЙ ДИЗАЙН';
    const tagW = tw(ctx, tag, F.mono(600, 12.5), 2.5) + 30;
    al(ctx, tagA); ctx.strokeStyle = COL.green; ctx.setLineDash([4, 4]); ctx.lineWidth = 1.2;
    ctx.beginPath(); ctx.roundRect(R.x, R.y - 30, tagW, 30, 15); ctx.stroke(); ctx.setLineDash([]);
    text(ctx, tag, R.x + tagW / 2, R.y - 10, F.mono(600, 12.5), COL.green, tagA, 'center', 2.5);
    const items = [
      { h: 'ПЛАН ВЕРСИИ 0.1 BETA', at: 38.7 },
      { n: 'GNOME', d: 'рабочее окружение', s: 'планируется', at: 38.9 },
      { n: 'Live ISO', d: 'запуск без установки', s: 'планируется', at: 39.3 },
      { n: 'Calamares', d: 'графический установщик', s: 'планируется', at: 39.7 },
      { h: 'БУДУЩИЕ ВЕРСИИ', at: 40.6 },
      { n: 'EPkg  ·  .ecx', d: 'свой пакетный менеджер и формат', s: 'в планах', at: 40.8 },
    ];
    let y = R.y + 36;
    for (const it of items) {
      const p = E.outC(prog(t, it.at, it.at + 0.7));
      const dx = (1 - p) * -20;
      if (it.h) {
        text(ctx, it.h, R.x + dx, y + 18, F.mono(600, 13), COL.green, p, 'left', 3);
        al(ctx, p * 0.3); ctx.fillStyle = COL.green; ctx.fillRect(R.x + dx, y + 30, R.w * p, 1);
        y += 46; continue;
      }
      const ny = y + 22;
      // planned indicator: dashed ring with slowly orbiting dot
      al(ctx, p * 0.8); ctx.strokeStyle = COL.green; ctx.lineWidth = 1.4; ctx.setLineDash([2.5, 3.5]);
      ctx.beginPath(); ctx.arc(R.x + 11 + dx, ny, 10, 0, TAU); ctx.stroke(); ctx.setLineDash([]);
      const an = t * 2.2 + it.at;
      al(ctx, p); ctx.fillStyle = COL.green; ctx.beginPath(); ctx.arc(R.x + 11 + dx + Math.cos(an) * 10, ny + Math.sin(an) * 10, 2.4, 0, TAU); ctx.fill();
      text(ctx, it.n, R.x + 40 + dx, ny + 1, F.ui(650, 21), COL.white, p);
      text(ctx, it.d, R.x + 40 + dx, ny + 23, F.ui(400, 14.5), COL.gray, p, 'left', 0.2);
      const sw = tw(ctx, it.s.toUpperCase(), F.mono(500, 11), 1.5) + 20;
      const sx = R.x + R.w - sw + dx;
      al(ctx, p * 0.85); ctx.strokeStyle = 'rgba(160,220,185,0.45)'; ctx.lineWidth = 1;
      ctx.beginPath(); ctx.roundRect(sx, ny - 12, sw, 24, 12); ctx.stroke();
      text(ctx, it.s.toUpperCase(), sx + sw / 2, ny + 4, F.mono(500, 11), COL.soft, p, 'center', 1.5);
      y += 64;
    }
    lowerShade(ctx, A, PORT ? 0.76 : 0.74);
    const cl = capLayout();
    chapter(ctx, '05', 'БУДУЩЕЕ', cl.x, cl.chY, t, 36.6, 45.2);
    caption(ctx, PORT ? ['Eclipse Linux 0.1 Beta —', 'уже в разработке.'] : ['Eclipse Linux 0.1 Beta — уже в разработке.'], cl.x, cl.y, t, 40.7, 45.15, { size: PORT ? 60 : 58 });
  }

  // Scene 6 — finale (45.4–56 s)
  function scene6(ctx, t) {
    const L = PORT
      ? { y: CY - 300, r: 132, wmY: CY + 10, wm: 112, stacked: true, tagY: CY + 250, tag: 30, urlY: CY + 340, url: 30 }
      : { y: CY - 150, r: 106, wmY: CY + 80, wm: 100, stacked: false, tagY: CY + 156, tag: 29, urlY: CY + 250, url: 28 };
    GA = 1;
    const hit = 46.0;
    const push = E.ioS(prog(t, 46.0, 56));
    ctx.save();
    const sc = 1 + 0.035 * push;
    ctx.translate(CX, CY); ctx.scale(sc, sc); ctx.translate(-CX, -CY);
    // anticipation: a point of light gathering
    const pre = prog(t, 45.35, hit);
    if (t < hit + 0.3) {
      const pa = E.inC(pre) * (1 - prog(t, hit, hit + 0.3));
      const R = 4 + 40 * E.inC(pre);
      const g = ctx.createRadialGradient(CX, L.y, 0, CX, L.y, R * 3);
      g.addColorStop(0, 'rgba(230,255,240,1)'); g.addColorStop(0.25, ga(0.5)); g.addColorStop(1, ga(0));
      al(ctx, pa); ctx.fillStyle = g; ctx.beginPath(); ctx.arc(CX, L.y, R * 3, 0, TAU); ctx.fill();
      streak(ctx, CX, L.y, VW * 0.9 * E.inC(pre), 1.5, pa * 0.8);
    }
    if (t >= hit) {
      const k = t - hit;
      const ex = E.outE(prog(t, hit, hit + 0.9));
      // shockwave
      for (const [d, w] of [[0, 1], [0.12, 0.6]]) {
        const sp = prog(t, hit + d, hit + d + 1.6);
        if (sp > 0 && sp < 1) {
          al(ctx, (1 - sp) * 0.5 * w); ctx.strokeStyle = COL.green; ctx.lineWidth = 2 + 10 * (1 - sp);
          ctx.beginPath(); ctx.arc(CX, L.y, L.r * (1 + E.outC(sp) * 9), 0, TAU); ctx.stroke();
        }
      }
      // ambient background bloom
      const amb = ctx.createRadialGradient(CX, L.y, 0, CX, L.y, VW * 0.8);
      amb.addColorStop(0, ga(0.10 + 0.03 * Math.sin(k * 1.3))); amb.addColorStop(0.5, ga(0.025)); amb.addColorStop(1, ga(0));
      al(ctx, ex); ctx.fillStyle = amb; ctx.fillRect(-VW, -VH, VW * 3, VH * 3);
      dust(ctx, t, defaultCam(-1400), 90, 606, ex * 0.9);
      drawMark(ctx, CX, L.y, L.r * (0.55 + 0.45 * ex), {
        draw: 1, glow: ex, cres: 1,
        rays: 0.45 + 1.4 * Math.exp(-k * 2.2) + 0.08 * Math.sin(k * 1.7),
        rot: t * 0.02, bead: Math.exp(-k * 3.2) * 0.9, logo: LOGO ? E.ioS(prog(t, hit + 0.6, hit + 1.4)) : 0,
      });
      // flash
      const fl = Math.exp(-k * 5.5);
      if (fl > 0.01) {
        ctx.save(); ctx.setTransform(1, 0, 0, 1, 0, 0);
        ctx.globalAlpha = 0.2 * fl; ctx.fillStyle = 'rgb(200,255,225)'; ctx.fillRect(0, 0, ctx.canvas.width, ctx.canvas.height);
        ctx.restore();
      }
      wordmark(ctx, CX, L.wmY, L.wm, prog(t, hit + 0.35, hit + 2.0), L.stacked);
      const tg = E.outC(prog(t, hit + 1.5, hit + 2.7));
      text(ctx, 'BEYOND THE FAMILIAR.', CX, L.tagY + (1 - tg) * 14, F.disp(400, L.tag), COL.soft, tg, 'center', lerp(L.tag * 0.9, L.tag * 0.48, tg));
      const up = E.outC(prog(t, hit + 2.6, hit + 3.6));
      const url = 'https://eclipse-linux.site';
      const uw = tw(ctx, url, F.mono(500, L.url), 0.5);
      text(ctx, url, CX, L.urlY, F.mono(500, L.url), COL.green, up, 'center', 0.5);
      al(ctx, up * 0.7); ctx.fillStyle = COL.green;
      ctx.fillRect(CX - uw / 2, L.urlY + 14, uw * E.ioC(prog(t, hit + 2.9, hit + 4.0)), 1.5);
    }
    ctx.restore();
  }

  // ── post: vignette, grain ────────────────────────────────────────────────
  let NOISE = null;
  function makeNoise(n) {
    const c = document.createElement('canvas'); c.width = c.height = n;
    const x = c.getContext('2d'), id = x.createImageData(n, n), r = mulberry32(1234);
    for (let i = 0; i < n * n; i++) {
      const v = 110 + (r() + r() + r() - 1.5) * 95;
      id.data[i * 4] = id.data[i * 4 + 1] = id.data[i * 4 + 2] = clamp(v, 0, 255); id.data[i * 4 + 3] = 255;
    }
    x.putImageData(id, 0, 0);
    return c;
  }
  function post(ctx, t, opt) {
    const W = ctx.canvas.width, H = ctx.canvas.height;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalCompositeOperation = 'source-over';
    const vg = ctx.createRadialGradient(W / 2, H / 2, Math.min(W, H) * 0.32, W / 2, H / 2, Math.hypot(W, H) * 0.56);
    vg.addColorStop(0, 'rgba(0,0,0,0)'); vg.addColorStop(1, 'rgba(0,0,0,0.6)');
    ctx.globalAlpha = 1; ctx.fillStyle = vg; ctx.fillRect(0, 0, W, H);
    if (opt.grain !== false) {
      if (!NOISE) NOISE = makeNoise(256);
      const r = mulberry32(FRAME * 7919 + 13);
      const tile = 256 * Math.max(1, Math.round(S));
      const ox = -Math.floor(r() * tile), oy = -Math.floor(r() * tile);
      ctx.globalAlpha = 0.032; ctx.imageSmoothingEnabled = false;
      for (let y = oy; y < H; y += tile) for (let x = ox; x < W; x += tile) ctx.drawImage(NOISE, x, y, tile, tile);
      ctx.imageSmoothingEnabled = true;
    }
    const f = prog(t, 55.15, 56);
    if (f > 0) { ctx.globalAlpha = E.ioS(f); ctx.fillStyle = '#000'; ctx.fillRect(0, 0, W, H); }
    const fi = 1 - prog(t, 0, 0.35);
    if (fi > 0) { ctx.globalAlpha = fi; ctx.fillStyle = '#000'; ctx.fillRect(0, 0, W, H); }
    ctx.globalAlpha = 1;
  }

  // ── main ─────────────────────────────────────────────────────────────────
  const SCENES = [
    [0, 8.6, scene1],
    [7.8, 16.1, scene2],
    [15.9, 28.4, scene3],
    [27.6, 36.4, scene4],
    [35.6, 46.0, scene5],
    [45.3, 56.01, scene6],
  ];
  function render(ctx, t, opt = {}) {
    const W = ctx.canvas.width, H = ctx.canvas.height;
    PORT = H > W;
    VW = PORT ? 1080 : 1920; VH = PORT ? 1920 : 1080;
    S = W / VW; CX = VW / 2; CY = VH / 2;
    FRAME = Math.round(t * FPS);
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalAlpha = 1; ctx.globalCompositeOperation = 'source-over'; ctx.filter = 'none'; ctx.shadowBlur = 0;
    ctx.fillStyle = COL.bg; ctx.fillRect(0, 0, W, H);
    ctx.setTransform(S, 0, 0, S, 0, 0);
    for (const [a, b, fn] of SCENES) {
      if (t >= a && t < b) { GA = 1; ctx.save(); fn(ctx, t); ctx.restore(); }
    }
    GA = 1;
    ctx.save(); scanTransition(ctx, t); ctx.restore();
    post(ctx, t, opt);
  }

  root.EclipsePromo = {
    DURATION, FPS, render,
    setLogo(img) { LOGO = img || null; },
    fonts: ['300 40px "Inter Display"', '400 40px "Inter Display"', '500 40px "Inter Display"', '600 40px "Inter Display"', '800 40px "Inter Display"',
      '400 20px "Inter"', '500 20px "Inter"', '600 20px "Inter"', '650 20px "Inter"', '700 20px "Inter"', '400 16px "JetBrains Mono"', '500 16px "JetBrains Mono"', '600 16px "JetBrains Mono"', '700 16px "JetBrains Mono"'],
  };
})(typeof window !== 'undefined' ? window : globalThis);
