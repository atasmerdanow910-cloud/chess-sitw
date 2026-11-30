import { Controller, Get, Param, Query, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { CatalogService, ShopDetail } from '../catalog/catalog.service';
import { Public } from '../common/auth-user';

/** The Android package of the app: the "open in the app" link names it. */
const PACKAGE = 'click.sstymmarket.bazar_tm';
export const SHOP_CODE = /^[0-9a-z]{8}$/;

const escape = (text: string) =>
  text.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

const TEXT = {
  ru: {
    open: 'Открыть в приложении',
    download: 'Скачать приложение',
    old: 'Для старых телефонов',
    products: (n: number) => `Товаров: ${n}`,
    reviews: (n: number) => `отзывов: ${n}`,
    verified: 'Проверенный торговец',
    missing: 'Магазин не найден или временно закрыт',
    missingHint: 'Откройте Bazar TM — там тысячи товаров торговцев Туркменистана.',
    about: 'Магазин в Bazar TM — маркетплейсе торговцев Туркменистана',
  },
  tk: {
    open: 'Programmada aç',
    download: 'Programmany ýükle',
    old: 'Köne telefonlar üçin',
    products: (n: number) => `Harytlar: ${n}`,
    reviews: (n: number) => `syn: ${n}`,
    verified: 'Barlanan söwdagär',
    missing: 'Dükan tapylmady ýa-da wagtlaýyn ýapyk',
    missingHint: 'Bazar TM-i açyň — Türkmenistanyň söwdagärleriniň müňlerçe harydy bar.',
    about: 'Bazar TM-däki dükan — Türkmenistanyň söwdagärleriniň marketpleýsi',
  },
};

/** The small public page of a shop's link and QR code (spec, section 11). No scripts, every text escaped. */
export function shopPage(shop: ShopDetail | null, code: string, lang: 'ru' | 'tk', origin: string): string {
  const t = TEXT[lang];
  const apk = `${origin}/bazar-tm-arm64.apk`;
  // Chrome on Android opens the app, or downloads it when the app is not there yet.
  const intent = `intent://open/s/${code}#Intent;scheme=bazartm;package=${PACKAGE};S.browser_fallback_url=${encodeURIComponent(apk)};end`;
  const name = shop ? escape(shop.name) : 'Bazar TM';
  const initials = escape(
    (shop?.name ?? 'Bazar TM')
      .split(/\s+/)
      .slice(0, 2)
      .map((w) => w.charAt(0).toUpperCase())
      .join(''),
  );
  const facts = shop
    ? [
        t.products(shop.productCount),
        shop.rating.count ? `★ ${shop.rating.average} · ${t.reviews(shop.rating.count)}` : null,
        shop.verified ? `✓ ${t.verified}` : null,
      ].filter(Boolean)
    : [];
  return `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${name} — Bazar TM</title>
<meta name="description" content="${escape(shop?.description?.slice(0, 160) || t.about)}">
<meta property="og:title" content="${name}">
<meta property="og:description" content="${escape(shop?.description?.slice(0, 160) || t.about)}">
<style>
  :root { color-scheme: light dark; --bg: #ECEEF2; --card: #FFFFFF; --text: #0F1720; --muted: #5B6472; --accent: #0F7B52; }
  @media (prefers-color-scheme: dark) { :root { --bg: #0B0E13; --card: #151A21; --text: #EEF2F7; --muted: #9AA4B2; --accent: #1FA36D; } }
  * { box-sizing: border-box; }
  body { margin: 0; background: var(--bg); color: var(--text); font: 16px/1.45 system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif; }
  main { max-width: 440px; margin: 0 auto; padding: 32px 16px 40px; }
  .card { background: var(--card); border-radius: 18px; padding: 24px 20px; text-align: center; }
  .logo { width: 88px; height: 88px; border-radius: 22px; margin: 0 auto 16px; object-fit: cover; display: grid; place-items: center;
    background: var(--accent); color: #fff; font-weight: 800; font-size: 32px; }
  h1 { font-size: 24px; margin: 0 0 6px; overflow-wrap: anywhere; }
  .facts { color: var(--muted); margin: 0 0 14px; font-size: 14px; }
  .desc { margin: 0 0 22px; white-space: pre-line; overflow-wrap: anywhere; }
  .btn { display: block; padding: 14px; border-radius: 12px; text-decoration: none; font-weight: 700; margin-top: 10px; border: 1px solid var(--accent); color: var(--accent); }
  .btn.primary { background: var(--accent); color: #fff; }
  .small { display: inline-block; margin-top: 14px; color: var(--muted); font-size: 14px; }
  .lang { text-align: center; margin-top: 18px; font-size: 14px; }
  .lang a { color: var(--muted); }
</style>
</head>
<body>
<main>
  <div class="card">
    ${shop?.logoUrl ? `<img class="logo" src="${escape(shop.logoUrl)}" alt="">` : `<div class="logo">${initials}</div>`}
    <h1>${shop ? name : escape(t.missing)}</h1>
    ${facts.length ? `<p class="facts">${facts.map((f) => escape(f!)).join(' · ')}</p>` : ''}
    <p class="desc">${shop ? escape(shop.description ?? '') : escape(t.missingHint)}</p>
    <a class="btn primary" href="${escape(intent)}">${escape(t.open)}</a>
    <a class="btn" href="/bazar-tm-arm64.apk">${escape(t.download)}</a>
    <a class="small" href="/bazar-tm.apk">${escape(t.old)}</a>
  </div>
  <p class="lang"><a href="?lang=tk">Türkmençe</a> · <a href="?lang=ru">Русский</a></p>
</main>
</body>
</html>
`;
}

/**
 * https://<site>/s/<code>: what a shop's QR code or shared link opens. Outside /api/v1 (nginx sends
 * /s/ here). The app opens the same address itself when it is installed.
 */
@Public()
@Controller('s')
export class ShopLinkController {
  constructor(private readonly catalog: CatalogService) {}

  @Get(':code')
  async page(@Param('code') code: string, @Query('lang') choice: unknown, @Req() req: Request, @Res() res: Response): Promise<void> {
    const wanted = typeof choice === 'string' ? choice : '';
    const lang = wanted === 'tk' || (wanted !== 'ru' && /\btk\b/i.test(req.get('accept-language') ?? '')) ? 'tk' : 'ru';
    const normalized = code.toLowerCase();
    const shop = SHOP_CODE.test(normalized) ? await this.catalog.shopByCode(normalized).catch(() => null) : null;
    const host = req.get('host') ?? '';
    const origin = /^[a-z0-9.-]+(:\d+)?$/i.test(host) ? `${req.protocol}://${host}` : '';
    res
      .status(shop ? 200 : 404)
      .set({
        'Content-Type': 'text/html; charset=utf-8',
        // A page of text and links only: no scripts, no frames, pictures from this site.
        'Content-Security-Policy': "default-src 'none'; img-src 'self'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
        'Cache-Control': 'public, max-age=300',
      })
      .send(shopPage(shop, SHOP_CODE.test(normalized) ? normalized : '', lang, origin));
  }
}
