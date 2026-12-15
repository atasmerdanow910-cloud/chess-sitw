// Frame-accurate renderer: drives index.html with headless Chromium (Playwright),
// captures every frame and pipes it into ffmpeg.
//
//   node scripts/render.mjs --out output/video.mp4 [--fps 30] [--ss 2] [--workers 4]
//   node scripts/render.mjs --stills 1.0,4.5,12 --dir output/stills     (PNG stills)
//
// --ss 2 renders at 3840x2160 and downsamples to 1920x1080 (smoother edges and
// sub-pixel motion). Colours are converted with the BT.709 matrix and tagged.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const require_ = (await import('node:module')).createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require_('playwright')); }
catch { ({ chromium } = await import('/opt/node-tools/node_modules/playwright/index.mjs')); }

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, arr) => {
  if (a.startsWith('--')) acc.push([a.slice(2), arr[i + 1] && !arr[i + 1].startsWith('--') ? arr[i + 1] : true]);
  return acc;
}, []));
const FPS = +(args.fps || 30);
const SS = +(args.ss || 2);
const WORKERS = +(args.workers || 4);
const OUT = args.out || 'output/eclipse-linux-mini-silent.mp4';
const CRF = args.crf || '14';

// ---- tiny static server (fonts need http, not file://) ----
const TYPES = { '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript',
  '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.png': 'image/png', '.json': 'application/json' };
const server = http.createServer((req, res) => {
  const p = path.join(ROOT, decodeURIComponent(req.url.split('?')[0]));
  if (!p.startsWith(ROOT)) { res.writeHead(403); return res.end(); }
  fs.readFile(p, (err, data) => {
    if (err) { res.writeHead(404); return res.end(); }
    res.writeHead(200, { 'Content-Type': TYPES[path.extname(p)] || 'application/octet-stream' });
    res.end(data);
  });
}).listen(0, '127.0.0.1');
await new Promise(r => server.on('listening', r));
const URL_ = `http://127.0.0.1:${server.address().port}/index.html`;

const browser = await chromium.launch({ args: ['--force-color-profile=srgb', '--disable-lcd-text', '--font-render-hinting=none'] });
async function newPage() {
  const page = await browser.newPage({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: SS });
  await page.addInitScript(() => { window.__RENDER__ = true; });
  page.on('pageerror', e => console.error('page error:', e.message));
  page.on('console', m => { if (m.type() === 'error') console.error('console:', m.text()); });
  await page.goto(URL_);
  await page.evaluate(() => window.ready);
  const cdp = await page.context().newCDPSession(page);
  return { page, cdp };
}
async function frameAt({ page, cdp }, t) {
  await page.evaluate(t => new Promise(r => { window.renderFrame(t); requestAnimationFrame(() => requestAnimationFrame(r)); }), t);
  const { data } = await cdp.send('Page.captureScreenshot', { format: 'png', optimizeForSpeed: true,
    clip: { x: 0, y: 0, width: 1920, height: 1080, scale: SS } });
  return Buffer.from(data, 'base64');
}

if (args.stills) {
  const dir = args.dir || 'output/stills';
  fs.mkdirSync(path.resolve(ROOT, dir), { recursive: true });
  const w = await newPage();
  for (const t of String(args.stills).split(',').map(Number)) {
    const png = await frameAt(w, t);
    const f = path.resolve(ROOT, dir, `t${t.toFixed(2).padStart(6, '0')}.png`);
    fs.writeFileSync(f, png);
    console.log('still', f);
  }
  await browser.close(); server.close();
  process.exit(0);
}

const workers = await Promise.all(Array.from({ length: WORKERS }, newPage));
const DURATION = await workers[0].page.evaluate(() => window.DURATION);
const FROM = +(args.from || 0), TO = Math.min(+(args.to || DURATION), DURATION);
const N = Math.round((TO - FROM) * FPS);
console.log(`rendering ${N} frames @ ${FPS} fps, ${1920 * SS}x${1080 * SS} -> 1920x1080, ${WORKERS} workers`);

fs.mkdirSync(path.dirname(path.resolve(ROOT, OUT)), { recursive: true });
const ff = spawn('ffmpeg', ['-y', '-hide_banner', '-loglevel', 'error',
  '-f', 'image2pipe', '-framerate', String(FPS), '-c:v', 'png', '-i', '-',
  '-vf', `scale=1920:1080:flags=lanczos+accurate_rnd+full_chroma_int:out_color_matrix=bt709:out_range=tv,format=yuv420p`,
  '-c:v', 'libx264', '-preset', 'slow', '-crf', CRF, '-tune', 'animation',
  '-x264-params', 'aq-mode=3',
  '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-color_range', 'tv',
  '-movflags', '+faststart', path.resolve(ROOT, OUT)], { stdio: ['pipe', 'inherit', 'inherit'] });
const ffDone = new Promise((res, rej) => ff.on('close', c => c === 0 ? res() : rej(new Error('ffmpeg exit ' + c))));

const ready = new Map();
let next = 0;
async function flush() {
  while (ready.has(next)) {
    const buf = ready.get(next); ready.delete(next); next++;
    if (!ff.stdin.write(buf)) await new Promise(r => ff.stdin.once('drain', r));
  }
}
let flushing = Promise.resolve();
const t0 = Date.now();
await Promise.all(workers.map(async (w, k) => {
  for (let i = k; i < N; i += WORKERS) {
    // keep memory bounded: do not run too far ahead of the writer
    while (i - next > WORKERS * 6) await new Promise(r => setTimeout(r, 5));
    const png = await frameAt(w, FROM + i / FPS);
    ready.set(i, png);
    flushing = flushing.then(flush);
    if (i % (FPS * 2) === 0) {
      const el = (Date.now() - t0) / 1000;
      process.stdout.write(`  frame ${i}/${N}  ${(i / el).toFixed(1)} fps\n`);
    }
  }
}));
await flushing;
ff.stdin.end();
await ffDone;
console.log(`done: ${OUT} in ${((Date.now() - t0) / 1000).toFixed(1)} s`);
await browser.close(); server.close();
