#!/usr/bin/env node
// Frame-accurate export of the promo animation with headless Chromium (Playwright).
//
//   node tools/render.mjs --w 3840 --h 2160 --out /path/frames            # all frames as PNG
//   node tools/render.mjs --w 1920 --h 1080 --stills 2,4.1,12 --out shots  # selected stills
//   options: --page philosophy.html  --fps 30  --from 0  --to 56  --workers 3  --logo assets/logo.svg
import { createRequire } from 'node:module';
import { mkdirSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { resolve, dirname, extname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const require = createRequire(import.meta.url);
let chromium;
try { ({ chromium } = require('playwright')); } catch { ({ chromium } = createRequire('/opt/node22/lib/node_modules/')('playwright')); }

const here = dirname(fileURLToPath(import.meta.url));
const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, arr) => {
  if (a.startsWith('--')) acc.push([a.slice(2), arr[i + 1] && !arr[i + 1].startsWith('--') ? arr[i + 1] : true]);
  return acc;
}, []));
const W = +(args.w || 3840), H = +(args.h || 2160), FPS = +(args.fps || 30);
const out = resolve(args.out || 'frames');
const workers = +(args.workers || 3);
mkdirSync(out, { recursive: true });

let jobs;
if (args.stills) {
  jobs = String(args.stills).split(',').map((s) => ({ t: +s, file: `still_${(+s).toFixed(2).padStart(6, '0')}.png` }));
} else {
  const from = +(args.from || 0), to = +(args.to || 56);
  const f0 = Math.round(from * FPS), f1 = Math.round(to * FPS);
  jobs = [];
  for (let f = f0; f < f1; f++) jobs.push({ t: f / FPS, file: `f_${String(f).padStart(5, '0')}.png` });
}

let logoData = null;
if (args.logo) {
  const p = resolve(args.logo);
  if (existsSync(p)) {
    const mime = { '.svg': 'image/svg+xml', '.png': 'image/png', '.webp': 'image/webp', '.jpg': 'image/jpeg' }[extname(p).toLowerCase()] || 'image/png';
    logoData = `data:${mime};base64,${readFileSync(p).toString('base64')}`;
  } else console.warn(`logo not found: ${p} — using the built-in eclipse mark`);
}

const pageFile = args.page || 'index.html'; // index.html = film 1, philosophy.html = film 2
const url = pathToFileURL(resolve(here, '../src', pageFile)).href + `?render=1&w=${W}&h=${H}`;
let done = 0;
const started = Date.now();

async function worker(k) {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 800, height: 600 } });
  page.on('pageerror', (e) => console.error('pageerror', e.message));
  page.on('console', (m) => { if (m.type() === 'error') console.error('console', m.text()); });
  await page.goto(url);
  await page.waitForFunction('window.promoReady === true', null, { timeout: 60000 });
  if (logoData) await page.evaluate((d) => window.promoSetLogo(d), logoData);
  for (let i = k; i < jobs.length; i += workers) {
    const j = jobs[i];
    const dataUrl = await page.evaluate((t) => window.promoFrame(t, 'image/png'), j.t);
    writeFileSync(resolve(out, j.file), Buffer.from(dataUrl.slice(dataUrl.indexOf(',') + 1), 'base64'));
    done++;
    if (done % 30 === 0 || done === jobs.length) {
      const el = (Date.now() - started) / 1000;
      process.stdout.write(`\r${done}/${jobs.length} frames · ${el.toFixed(0)}s elapsed · ETA ${((el / done) * (jobs.length - done)).toFixed(0)}s   `);
    }
  }
  await browser.close();
}
await Promise.all(Array.from({ length: Math.min(workers, jobs.length) }, (_, k) => worker(k)));
process.stdout.write(`\ndone: ${jobs.length} images → ${out}\n`);
