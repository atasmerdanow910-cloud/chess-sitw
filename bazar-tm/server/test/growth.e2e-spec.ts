import { BroadcastsService } from '../src/broadcasts/broadcasts';
import { PushMessage, PushSender, SendResult } from '../src/push/push.service';
import { bearer, createTestApp, makeSeller, registerBuyer, signInOwner, Signed, TestContext } from './helpers';

/** Catches notifications instead of sending them to Google. */
class FakeSender implements PushSender {
  readonly enabled = true;
  readonly sent: Array<{ token: string; message: PushMessage }> = [];

  async send(token: string, message: PushMessage): Promise<SendResult> {
    this.sent.push({ token, message });
    return 'ok';
  }

  to(token: string) {
    return this.sent.filter((s) => s.token === token).map((s) => s.message);
  }
}

type Seller = Signed & { shopId: string };
const contact = { customerName: 'Aýna', customerPhone: '+993 65 444555', address: 'Aşgabat' };

/**
 * Day 8 for growth: the seller's figures, the owner's messages to sellers or buyers, the shop's
 * link and QR page, the "verified trader" badge.
 */
describe('Seller figures, broadcasts, shop links, verified badge (e2e)', () => {
  let ctx: TestContext;
  let sender: FakeSender;
  let owner: Signed;
  let shop: Seller;
  let other: Seller;
  let buyer: Signed;

  const api = () => ctx.api();
  const as = (who: Signed) => ({
    get: (url: string) => api().get(`/api/v1${url}`).set('Authorization', bearer(who)),
    put: (url: string, body: object) => api().put(`/api/v1${url}`).set('Authorization', bearer(who)).send(body),
    post: (url: string, body: object = {}) => api().post(`/api/v1${url}`).set('Authorization', bearer(who)).send(body),
    patch: (url: string, body: object) => api().patch(`/api/v1${url}`).set('Authorization', bearer(who)).send(body),
  });
  const product = async (seller: Signed, title: string, price = 50) =>
    (await as(seller).post('/seller/products', { title, categoryId: 'phones', price, stock: 20 }).expect(201)).body.id as string;

  beforeAll(async () => {
    sender = new FakeSender();
    ctx = await createTestApp({}, { pushSender: sender });
    owner = await signInOwner(ctx);
    shop = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    other = await makeSeller(ctx, owner, 'Merjen Moda');
    buyer = await registerBuyer(ctx, 'Aýna');
    await as(shop).put('/devices/current', { platform: 'android', pushToken: 'seller-phone' }).expect(200);
    await as(buyer).put('/devices/current', { platform: 'android', pushToken: 'buyer-phone' }).expect(200);
  });

  afterAll(async () => {
    await ctx.close();
  });

  describe("the seller's figures", () => {
    it('counts views, orders by day and status, money of handed-over orders, popular products', async () => {
      const phone = await product(shop, 'Телефон', 1000);
      const cable = await product(shop, 'Кабель', 50);
      await product(shop, 'Чехол', 20);
      await ctx.db.pool.query('UPDATE products SET views = 40 WHERE id = $1', [phone]);
      await ctx.db.pool.query('UPDATE products SET views = 7 WHERE id = $1', [cable]);
      const first = (await as(buyer).post('/orders', { ...contact, items: [{ productId: cable, qty: 3 }] }).expect(201)).body;
      for (const status of ['confirmed', 'shipping', 'delivered']) await as(shop).patch(`/seller/orders/${first.id}`, { status }).expect(200);
      await as(buyer).post('/orders', { ...contact, items: [{ productId: phone, qty: 1 }] }).expect(201);
      const cancelled = (await as(buyer).post('/orders', { ...contact, items: [{ productId: phone, qty: 1 }] }).expect(201)).body;
      await as(buyer).post(`/orders/${cancelled.id}/cancel`, {}).expect(200);

      const stats = (await as(shop).get('/seller/stats').expect(200)).body;
      expect(stats).toMatchObject({
        views: 47,
        products: { total: 3, visible: 3, outOfStock: 0 },
        orders: { new: 1, delivered: 1, cancelled: 1, total: 3 },
        revenue: { month: 150, total: 150 },
        rating: { average: null, count: 0 },
      });
      expect(stats.ordersByDay).toHaveLength(14);
      const today = new Date(Date.now() + 5 * 3600_000).toISOString().slice(0, 10);
      // Three orders today; the cancelled one is not in the sum.
      expect(stats.ordersByDay[13]).toEqual({ day: today, orders: 3, amount: 1150 });
      expect(stats.topViewed.map((p: { title: string; value: number }) => [p.title, p.value])).toEqual([
        ['Телефон', 40],
        ['Кабель', 7],
      ]);
      expect(stats.topOrdered.map((p: { title: string; value: number }) => [p.title, p.value])).toEqual([
        ['Кабель', 3],
        ['Телефон', 1],
      ]);
      // Another shop's figures don't mix in.
      expect((await as(other).get('/seller/stats').expect(200)).body).toMatchObject({ views: 0, orders: { total: 0 } });
      await as(buyer).get('/seller/stats').expect(403);
      await api().get('/api/v1/seller/stats').expect(401);
    });
  });

  describe("the owner's messages", () => {
    it('go to sellers or buyers once a day each: in the app, by push, in the background check', async () => {
      const service = ctx.app.get(BroadcastsService);
      const deliver = jest.spyOn(service, 'deliver');
      for (const who of [shop, buyer]) await as(who).post('/admin/broadcasts', { audience: 'sellers', title: 'X', body: 'Y' }).expect(403);
      for (const wrong of [{ audience: 'all', title: 'X', body: 'Y' }, { audience: 'sellers', title: '', body: 'Y' }, { audience: 'sellers', title: 'X', body: 'y'.repeat(1001) }]) {
        await as(owner).post('/admin/broadcasts', wrong).expect(400);
      }

      const sent = (
        await as(owner)
          .post('/admin/broadcasts', { audience: 'sellers', title: 'Скидка на подписку', body: 'До конца месяца «Бизнес» — 150 TMT.' })
          .expect(201)
      ).body;
      expect(sent).toMatchObject({ audience: 'sellers', recipients: 2 });
      await deliver.mock.results[0].value;
      expect(sender.to('seller-phone').at(-1)).toMatchObject({
        title: 'Скидка на подписку',
        body: 'До конца месяца «Бизнес» — 150 TMT.',
        data: { type: 'announcements' },
      });
      expect(sender.to('buyer-phone').some((m) => m.title === 'Скидка на подписку')).toBe(false);

      const forSeller = (await as(shop).get('/announcements').expect(200)).body;
      expect(forSeller).toMatchObject({ unread: 1, items: [{ title: 'Скидка на подписку', isNew: true }] });
      expect((await as(buyer).get('/announcements').expect(200)).body).toEqual({ items: [], unread: 0 });
      const key = (await as(shop).put('/devices/current', { platform: 'android', pushToken: 'seller-phone' }).expect(200)).body.pollToken;
      expect((await api().get('/api/v1/devices/poll').set('Authorization', `Device ${key}`).expect(200)).body.announcements).toBe(1);
      await as(shop).post('/announcements/seen').expect(204);
      expect((await as(shop).get('/announcements/unread').expect(200)).body).toEqual({ count: 0 });
      expect((await as(shop).get('/announcements').expect(200)).body.items[0].isNew).toBe(false);

      // Once a day for each group.
      const again = (await as(owner).post('/admin/broadcasts', { audience: 'sellers', title: 'Ещё', body: 'Ещё' }).expect(429)).body;
      expect(again).toMatchObject({ error: 'broadcast_too_soon' });
      expect(again.retryAfterSeconds).toBeGreaterThan(23 * 3600);
      await as(owner).post('/admin/broadcasts', { audience: 'buyers', title: 'Новые магазины', body: 'Загляните в каталог' }).expect(201);
      expect((await as(buyer).get('/announcements/unread').expect(200)).body).toEqual({ count: 1 });

      const history = (await as(owner).get('/admin/broadcasts').expect(200)).body;
      expect(history.items.map((b: { audience: string }) => b.audience)).toEqual(['buyers', 'sellers']);
      expect(history.audiences.sellers).toMatchObject({ accounts: 2 });
      expect(history.audiences.sellers.nextAt).not.toBeNull();
      // Someone who signs up later does not get old news as new.
      const late = await registerBuyer(ctx, 'Merdan');
      expect((await as(late).get('/announcements').expect(200)).body.unread).toBe(0);
      const audit = await ctx.db.pool.query("SELECT count(*)::int AS n FROM audit_log WHERE action = 'broadcast.send'");
      expect(audit.rows[0].n).toBe(2);
    });
  });

  describe("the shop's link and QR page", () => {
    it('opens a page with the shop, escaped, and the ways to open or download the app', async () => {
      await as(shop).patch('/seller/shop', { name: '<b>Ak Ýol</b> & "Trade"', description: 'Телефоны <script>alert(1)</script>' }).expect(200);
      const { code } = (await as(shop).get('/seller/shop').expect(200)).body;
      expect(code).toMatch(/^[0-9a-f]{8}$/);

      const page = await api().get(`/s/${code}`).set('Accept-Language', 'ru-RU,ru;q=0.9').expect(200);
      expect(page.headers['content-type']).toContain('text/html');
      expect(page.headers['content-security-policy']).toContain("default-src 'none'");
      expect(page.text).toContain('&lt;b&gt;Ak Ýol&lt;/b&gt; &amp; &quot;Trade&quot;');
      expect(page.text).not.toContain('<script>');
      expect(page.text).toContain(`intent://open/s/${code}#Intent;scheme=bazartm;package=click.sstymmarket.bazar_tm;`);
      expect(page.text).toContain('href="/bazar-tm-arm64.apk"');
      expect(page.text).toContain('Открыть в приложении');
      expect((await api().get(`/s/${code.toUpperCase()}?lang=tk`).expect(200)).text).toContain('Programmada aç');

      const missing = await api().get('/s/zzzzzzzz').expect(404);
      expect(missing.text).toContain('Магазин не найден');
      await api().get('/s/..%2F..%2Fetc').expect(404);
      await api().get('/api/v1/s/' + code).expect(404);

      expect((await api().get(`/api/v1/catalog/shops/by-code/${code}`).expect(200)).body).toMatchObject({ id: shop.shopId, code });
      await api().get('/api/v1/catalog/shops/by-code/zzzzzzzz').expect(404);
      await api().get('/api/v1/catalog/shops/by-code/abc').expect(404);
      // A shop out of the catalog has no page.
      await as(owner).patch(`/admin/shops/${shop.shopId}`, { status: 'blocked' }).expect(200);
      await api().get(`/s/${code}`).expect(404);
      await api().get(`/api/v1/catalog/shops/by-code/${code}`).expect(404);
      await as(owner).patch(`/admin/shops/${shop.shopId}`, { status: 'active' }).expect(200);
      await as(shop).patch('/seller/shop', { name: 'Ak Ýol Trade', description: '' }).expect(200);
    });
  });

  describe('the "verified trader" badge', () => {
    it('is set by the owner only and shows in the catalog', async () => {
      await as(shop).patch(`/admin/shops/${shop.shopId}`, { verified: true }).expect(403);
      expect((await as(owner).patch(`/admin/shops/${shop.shopId}`, { verified: true }).expect(200)).body.verified).toBe(true);
      expect((await api().get(`/api/v1/catalog/shops/${shop.shopId}`).expect(200)).body.verified).toBe(true);
      const shops = (await api().get('/api/v1/catalog/shops').expect(200)).body.items as Array<{ id: string; verified: boolean }>;
      expect(shops.find((s) => s.id === shop.shopId)?.verified).toBe(true);
      expect(shops.find((s) => s.id === other.shopId)?.verified).toBe(false);
      const tiles = (await api().get(`/api/v1/catalog/products?shopId=${shop.shopId}`).expect(200)).body.items as Array<{ shop: { verified: boolean } }>;
      expect(tiles[0].shop.verified).toBe(true);
      expect((await as(shop).get('/seller/shop').expect(200)).body.verified).toBe(true);
      const audit = await ctx.db.pool.query("SELECT meta FROM audit_log WHERE action = 'shop.verified' AND target_id = $1", [shop.shopId]);
      expect(audit.rows).toEqual([{ meta: { verified: true } }]);
    });
  });
});
