#!/usr/bin/env node
// Рендер ролика Eclipse Linux: HTML-анимация → кадры (Chromium/Playwright) → MP4 (ffmpeg).
//
//   node tools/render.mjs video  --format 16x9 [--fps 30] [--workers 4] [--audio build/music.wav]
//   node tools/render.mjs stills --format 9x16 --times 1.5,7,14 [--out build/stills]
//   node tools/render.mjs encode --format 16x9 [--crf 18]     (только сборка из build/frames_<format>)
//
// Логотип берётся из assets/logo.svg (или assets/logo.png). Если файла нет,
// подставляется явная заглушка «LOGO», и рендер выводит предупреждение.
import { createRequire } from 'node:module';
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const { chromium } = require('playwright');

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const mode = args[0];
const opt = (name, def) => { const i = args.indexOf('--' + name); return i >= 0 ? args[i + 1] : def; };
const flag = (name) => args.includes('--' + name);

const format = opt('format', '16x9');
const fps = Number(opt('fps', '30'));
const workers = Number(opt('workers', '4'));
const [W, H] = format === '9x16' ? [1080, 1920] : [1920, 1080];

// ---------- маленький статический сервер (fetch не работает с file://) ----------
const MIME = { '.html': 'text/html; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png',
  '.otf': 'font/otf', '.ttf': 'font/ttf', '.js': 'text/javascript', '.jpg': 'image/jpeg', '.webp': 'image/webp' };
function serve() {
  return new Promise((resolve) => {
    const srv = http.createServer((req, res) => {
      const p = decodeURIComponent(new URL(req.url, 'http://x').pathname);
      const file = path.join(ROOT, p);
      if (!file.startsWith(ROOT) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { res.writeHead(404); res.end(); return; }
      res.writeHead(200, { 'Content-Type': MIME[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
      fs.createReadStream(file).pipe(res);
    });
    srv.listen(0, '127.0.0.1', () => resolve(srv));
  });
}

async function openPage(browser, base) {
  const ctx = await browser.newContext({ viewport: { width: W, height: H }, deviceScaleFactor: 1 });
  const page = await ctx.newPage();
  page.on('pageerror', (e) => console.error('[page error]', e.message));
  page.on('console', (m) => { if (m.type() === 'error') console.error('[console]', m.text()); });
  const extra = opt('logo') ? `&logo=${encodeURIComponent(opt('logo'))}` : '';
  const wm = flag('no-wordmark') ? '&wordmark=0' : '';
  await page.goto(`${base}/src/promo.html?format=${format}${extra}${wm}`);
  await page.waitForFunction(() => window.__ready === true, null, { timeout: 30000 });
  const cdp = await ctx.newCDPSession(page);
  return { page, cdp };
}

async function grab({ page, cdp }, t, file) {
  await page.evaluate((tt) => window.renderAt(tt), t);
  const { data } = await cdp.send('Page.captureScreenshot', { format: 'png', optimizeForSpeed: true });
  fs.writeFileSync(file, Buffer.from(data, 'base64'));
}

function run(cmd, argv) {
  return new Promise((resolve, reject) => {
    const p = spawn(cmd, argv, { stdio: ['ignore', 'inherit', 'inherit'] });
    p.on('close', (c) => (c === 0 ? resolve() : reject(new Error(`${cmd} exited ${c}`))));
  });
}

// кадры → MP4 (H.264 High, BT.709, yuv420p) + музыка (AAC 256 кбит/с)
async function encode(duration, dir) {
  const outFile = path.resolve(ROOT, opt('out', `out/eclipse-linux-promo-${format}.mp4`));
  fs.mkdirSync(path.dirname(outFile), { recursive: true });
  const audioPath = path.resolve(ROOT, opt('audio', 'build/music.wav'));
  const ff = ['-y', '-hide_banner', '-loglevel', 'warning', '-thread_queue_size', '64', '-framerate', String(fps), '-i', path.join(dir, '%05d.png')];
  if (fs.existsSync(audioPath)) ff.push('-i', audioPath);
  ff.push('-c:v', 'libx264', '-preset', 'slow', '-crf', String(opt('crf', '18')), '-tune', 'film',
    '-profile:v', 'high', '-g', String(fps * 2), '-pix_fmt', 'yuv420p',
    '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-color_range', 'tv',
    '-vf', 'scale=in_range=full:out_range=tv:out_color_matrix=bt709,format=yuv420p');
  if (opt('maxrate')) ff.push('-maxrate', opt('maxrate'), '-bufsize', opt('bufsize', opt('maxrate')));
  if (fs.existsSync(audioPath)) ff.push('-c:a', 'aac', '-b:a', '256k', '-ar', '48000', '-shortest');
  else console.warn('Музыка не найдена, видео будет без звука:', audioPath);
  ff.push('-movflags', '+faststart', '-t', String(duration), outFile);
  await run('ffmpeg', ff);
  const mb = fs.statSync(outFile).size / 1048576;
  console.log(`Готово: ${outFile} (${mb.toFixed(1)} МБ, ~${(mb * 8.389 / duration).toFixed(1)} Мбит/с)`);
}

const srv = await serve();
const base = `http://127.0.0.1:${srv.address().port}`;
const browser = await chromium.launch({ args: ['--font-render-hinting=none', '--disable-lcd-text', '--force-color-profile=srgb'] });

try {
  const probe = await openPage(browser, base);
  const info = await probe.page.evaluate(() => ({ logo: window.__logo, duration: window.__duration }));
  if (info.logo.placeholder) {
    console.warn('\n⚠  Логотип не найден: использована заглушка «LOGO». Положите оригинал в assets/logo.svg или assets/logo.png.\n');
  } else {
    console.log(`Логотип: ${info.logo.src} (${info.logo.w}×${info.logo.h})`);
  }

  if (mode === 'stills') {
    const out = path.resolve(ROOT, opt('out', 'build/stills'));
    fs.mkdirSync(out, { recursive: true });
    for (const t of opt('times', '1').split(',').map(Number)) {
      const f = path.join(out, `${format}_${t.toFixed(2)}.png`);
      await grab(probe, t, f);
      console.log(f);
    }
  } else if (mode === 'encode') {
    await encode(Number(opt('duration', info.duration)), path.resolve(ROOT, `build/frames_${format}`));
  } else if (mode === 'video') {
    const duration = Number(opt('duration', info.duration));
    const total = Math.round(duration * fps);
    const dir = path.resolve(ROOT, `build/frames_${format}`);
    fs.rmSync(dir, { recursive: true, force: true });
    fs.mkdirSync(dir, { recursive: true });
    const pages = [probe];
    for (let i = 1; i < workers; i++) pages.push(await openPage(browser, base));
    let next = 0, done = 0;
    const t0 = Date.now();
    await Promise.all(pages.map(async (pg) => {
      while (next < total) {
        const i = next++;
        await grab(pg, i / fps, path.join(dir, `${String(i).padStart(5, '0')}.png`));
        if (++done % 60 === 0 || done === total) {
          const el = (Date.now() - t0) / 1000;
          process.stdout.write(`\r${format}: ${done}/${total} кадров, ${el.toFixed(0)} с, ~${((total - done) * el / done).toFixed(0)} с осталось   `);
        }
      }
    }));
    console.log('');
    await encode(duration, dir);
    if (!flag('keep-frames')) fs.rmSync(dir, { recursive: true, force: true });
  } else {
    console.log('Использование: node tools/render.mjs video|stills --format 16x9|9x16 ...');
  }
} finally {
  await browser.close();
  srv.close();
}
