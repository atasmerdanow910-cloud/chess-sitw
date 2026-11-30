import sharp from 'sharp';
import { bearer, createTestApp, makeSeller, registerBuyer, signInOwner, Signed, TestContext } from './helpers';

type Seller = Signed & { shopId: string };

/**
 * The buyer's catalog: what is shown (and what never is), search in Russian and Turkmen,
 * filters, sorting, pages, the product and shop pages, view counting and the shop phone.
 */
describe('Buyer catalog (e2e)', () => {
  let ctx: TestContext;
  let owner: Signed;
  let sellerA: Seller;
  let sellerB: Seller;
  let blocked: Seller;
  let expired: Seller;
  let buyer: Signed;
  const id: Record<string, string> = {};

  const catalog = (path: string) => ctx.api().get(`/api/v1/catalog${path}`);
  const ids = (body: { items: Array<{ id: string }> }) => body.items.map((p) => p.id);
  const add = async (seller: Signed, body: object): Promise<string> =>
    (await ctx.api().post('/api/v1/seller/products').set('Authorization', bearer(seller)).send(body).expect(201)).body.id;
  const set = (productId: string, fields: { minutesAgo?: number; views?: number }) =>
    ctx.db.pool.query('UPDATE products SET created_at = now() - make_interval(mins => $2), views = $3 WHERE id = $1', [
      productId,
      fields.minutesAgo ?? 0,
      fields.views ?? 0,
    ]);

  beforeAll(async () => {
    ctx = await createTestApp();
    owner = await signInOwner(ctx);
    sellerA = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    sellerB = await makeSeller(ctx, owner, 'Merjen Moda');
    blocked = await makeSeller(ctx, owner, 'Blocked Shop');
    expired = await makeSeller(ctx, owner, 'Expired Shop');
    await makeSeller(ctx, owner, 'Empty Shop');
    buyer = await registerBuyer(ctx);

    id.redmi = await add(sellerA, {
      title: 'Redmi Note 14 Pro 8/256 ГБ',
      description: 'Глобальная версия.',
      categoryId: 'phones',
      price: 4850,
      stock: 7,
      colors: ['Синий', 'Чёрный'],
    });
    id.case = await add(sellerA, { title: 'Чехол для телефона', categoryId: 'phones', price: 99.5, stock: 30 });
    id.soldOut = await add(sellerA, { title: 'Power bank 20 000 мАч', categoryId: 'electronics', price: 390, stock: 0 });
    id.hidden = await add(sellerA, { title: 'Скрытый товар', categoryId: 'phones', price: 10, stock: 1 });
    id.deleted = await add(sellerA, { title: 'Удалённый товар', categoryId: 'phones', price: 10, stock: 1 });
    id.dress = await add(sellerB, { title: 'Ýüpek köýnek', categoryId: 'clothes', price: 1150, stock: 3, sizes: ['S', 'M'] });
    id.toy = await add(sellerB, { title: 'Ёлочная игрушка', categoryId: 'kids', price: 45, stock: 100 });
    id.ofBlocked = await add(blocked, { title: 'Товар заблокированного', categoryId: 'phones', price: 10, stock: 1 });
    id.ofExpired = await add(expired, { title: 'Товар неоплаченного', categoryId: 'phones', price: 10, stock: 1 });

    await ctx.api().patch(`/api/v1/seller/products/${id.hidden}`).set('Authorization', bearer(sellerA)).send({ visible: false }).expect(200);
    await ctx.api().delete(`/api/v1/seller/products/${id.deleted}`).set('Authorization', bearer(sellerA)).expect(204);
    const photo = await sharp({ create: { width: 1600, height: 1200, channels: 3, background: '#2563eb' } }).jpeg().toBuffer();
    await ctx
      .api()
      .post(`/api/v1/seller/products/${id.redmi}/photos`)
      .set('Authorization', bearer(sellerA))
      .attach('file', photo, { filename: 'redmi.jpg', contentType: 'image/jpeg' })
      .expect(201);
    await ctx
      .api()
      .patch('/api/v1/seller/shop')
      .set('Authorization', bearer(sellerA))
      .send({ address: 'Aşgabat, «Altyn Asyr», 3-nji hatar', hours: '09:00–19:00', phone: '+993 65 123123' })
      .expect(200);

    // The owner blocked one shop; another one did not pay after its free month.
    await ctx.db.pool.query("UPDATE shops SET status = 'blocked' WHERE id = $1", [blocked.shopId]);
    await ctx.db.pool.query("UPDATE shops SET subscription_until = now() - interval '10 days' WHERE id = $1", [expired.shopId]);
    // An invite that nobody redeemed yet: its shop is "pending".
    await ctx.api().post('/api/v1/admin/invites').set('Authorization', bearer(owner)).send({ sellerName: 'P', shopName: 'Pending Shop' }).expect(201);

    // Known ages and views make every sorting checkable. The sold-out power bank is the newest and
    // the most viewed, and still must come last: in-stock goods always go first.
    await set(id.soldOut, { minutesAgo: 1, views: 999 });
    await set(id.toy, { minutesAgo: 2, views: 0 });
    await set(id.dress, { minutesAgo: 3, views: 30 });
    await set(id.case, { minutesAgo: 4, views: 10 });
    await set(id.redmi, { minutesAgo: 5, views: 50 });
  });

  afterAll(async () => {
    await ctx.close();
  });

  describe('what buyers see', () => {
    it('lists only active products of active shops with a paid month, without signing in', async () => {
      const res = await catalog('/products?limit=50').expect(200);
      expect(new Set(ids(res.body))).toEqual(new Set([id.redmi, id.case, id.soldOut, id.dress, id.toy]));
      expect(res.body.total).toBe(5);
    });

    it.each(['hidden', 'deleted', 'ofBlocked', 'ofExpired'])('does not open the %s product page', async (which) => {
      const res = await catalog(`/products/${id[which]}`).expect(404);
      expect(res.body.error).toBe('not_found');
    });

    it('keeps hidden data: the seller still sees the hidden product', async () => {
      await ctx.api().get(`/api/v1/seller/products/${id.hidden}`).set('Authorization', bearer(sellerA)).expect(200);
    });

    it('lists only visible shops, counting only their visible products', async () => {
      const res = await catalog('/shops?limit=50').expect(200);
      const byName = Object.fromEntries(res.body.items.map((s: { name: string; productCount: number }) => [s.name, s.productCount]));
      expect(byName).toEqual({ 'Ak Ýol Trade': 3, 'Merjen Moda': 2, 'Empty Shop': 0 });
    });

    it.each(['blocked', 'expired'])('does not open the %s shop page', async (which) => {
      const shopId = which === 'blocked' ? blocked.shopId : expired.shopId;
      await catalog(`/shops/${shopId}`).expect(404);
    });

    it('answers ids that are not ids with "not found"', async () => {
      expect((await catalog('/products/abc').expect(404)).body.error).toBe('not_found');
      await catalog('/products/00000000-0000-4000-8000-000000000000').expect(404);
      await catalog('/shops/abc').expect(404);
    });
  });

  describe('search', () => {
    it.each([
      ['ЧЕХОЛ', 'case'],
      ['note 14', 'redmi'],
      ['yupek', 'dress'],
      ['ÝÜPEK KÖÝNEK', 'dress'],
      ['елочная', 'toy'],
    ])('"%s" finds the %s', async (query, which) => {
      const res = await catalog(`/products?search=${encodeURIComponent(query)}`).expect(200);
      expect(ids(res.body)).toEqual([id[which]]);
    });

    it('treats % and _ as plain characters, not wildcards', async () => {
      const res = await catalog(`/products?search=${encodeURIComponent('%')}`).expect(200);
      expect(res.body).toEqual({ items: [], hasMore: false, total: 0 });
    });

    it('ignores a query of only spaces', async () => {
      expect((await catalog('/products?search=%20%20').expect(200)).body.total).toBe(5);
    });

    it.each([
      ['ak yol', 'Ak Ýol Trade'],
      ['MERJEN', 'Merjen Moda'],
    ])('finds the shop by "%s"', async (query, name) => {
      const res = await catalog(`/shops?search=${encodeURIComponent(query)}`).expect(200);
      expect(res.body.items.map((s: { name: string }) => s.name)).toEqual([name]);
    });
  });

  describe('filters and sorting', () => {
    it('filters by category, price in manat and shop', async () => {
      expect(new Set(ids((await catalog('/products?categoryId=phones').expect(200)).body))).toEqual(new Set([id.redmi, id.case]));
      expect(new Set(ids((await catalog('/products?priceMin=99.5&priceMax=390').expect(200)).body))).toEqual(new Set([id.case, id.soldOut]));
      expect(new Set(ids((await catalog(`/products?shopId=${sellerB.shopId}`).expect(200)).body))).toEqual(new Set([id.dress, id.toy]));
    });

    it.each([
      ['cheap', ['toy', 'case', 'dress', 'redmi', 'soldOut']],
      ['expensive', ['redmi', 'dress', 'case', 'toy', 'soldOut']],
      ['popular', ['redmi', 'dress', 'case', 'toy', 'soldOut']],
      ['new', ['toy', 'dress', 'case', 'redmi', 'soldOut']],
    ])('sorts "%s" with sold-out goods last', async (sort, order) => {
      const res = await catalog(`/products?sort=${sort}`).expect(200);
      expect(ids(res.body)).toEqual(order.map((k) => id[k]));
    });

    it.each([
      ['a category in capitals', 'categoryId=PHONES'],
      ['a price with three decimals', 'priceMin=1.005'],
      ['a negative price', 'priceMax=-1'],
      ['an unknown sorting', 'sort=random'],
      ['a page of 51', 'limit=51'],
      ['a page too deep', 'offset=5001'],
      ['a shop that is not an id', 'shopId=abc'],
    ])('rejects %s', async (_name, query) => {
      expect((await catalog(`/products?${query}`).expect(400)).body.error).toBe('validation_failed');
    });
  });

  describe('pages', () => {
    it('gives pages that do not overlap, with the total on the first one', async () => {
      const first = (await catalog('/products?sort=cheap&limit=2').expect(200)).body;
      const second = (await catalog('/products?sort=cheap&limit=2&offset=2').expect(200)).body;
      const last = (await catalog('/products?sort=cheap&limit=2&offset=4').expect(200)).body;
      expect(first).toMatchObject({ hasMore: true, total: 5 });
      expect(second.hasMore).toBe(true);
      expect(second.total).toBeUndefined();
      expect(last.hasMore).toBe(false);
      expect([...ids(first), ...ids(second), ...ids(last)]).toEqual(['toy', 'case', 'dress', 'redmi', 'soldOut'].map((k) => id[k]));
    });
  });

  describe('product tiles and pages', () => {
    it('gives tiles the small photo, the shop and nothing private', async () => {
      const res = await catalog('/products?sort=expensive&limit=2').expect(200);
      const [redmi] = res.body.items;
      expect(Object.keys(redmi).sort()).toEqual(['categoryId', 'createdAt', 'id', 'photo', 'price', 'rating', 'shop', 'stock', 'title', 'views']);
      expect(redmi.rating).toEqual({ average: null, count: 0 });
      expect(redmi.shop).toEqual({ id: sellerA.shopId, name: 'Ak Ýol Trade', logoUrl: null, verified: false });
      expect(redmi.photo.thumbUrl).toMatch(new RegExp(`^/bazar-media/products/${sellerA.shopId}/[0-9a-f-]{36}_t\\.webp$`));
      expect(redmi.photo).toMatchObject({ width: 1280, height: 960 });
      const [caseTile] = (await catalog('/products?categoryId=phones&sort=cheap').expect(200)).body.items;
      expect(caseTile).toMatchObject({ id: id.case, price: 99.5, photo: null });
    });

    it('shows the full product page with photos, variants and where the shop is', async () => {
      const res = await catalog(`/products/${id.redmi}`).expect(200);
      expect(res.body).toMatchObject({
        id: id.redmi,
        title: 'Redmi Note 14 Pro 8/256 ГБ',
        description: 'Глобальная версия.',
        price: 4850,
        stock: 7,
        colors: ['Синий', 'Чёрный'],
        sizes: [],
        shop: { id: sellerA.shopId, name: 'Ak Ýol Trade', address: 'Aşgabat, «Altyn Asyr», 3-nji hatar', hours: '09:00–19:00' },
      });
      expect(res.body.photos).toHaveLength(1);
      expect(res.body.photos[0].url).toMatch(/\.webp$/);
      // The shop phone is never part of the product or shop page.
      expect(JSON.stringify(res.body)).not.toContain('123123');
    });

    it('counts a view once per hour per address', async () => {
      const views = async () => (await ctx.db.pool.query('SELECT views FROM products WHERE id = $1', [id.dress])).rows[0].views;
      const before = await views();
      await catalog(`/products/${id.dress}`).set('X-Forwarded-For', '203.0.113.1').expect(200);
      await catalog(`/products/${id.dress}`).set('X-Forwarded-For', '203.0.113.1').expect(200);
      expect(await views()).toBe(before + 1);
      await catalog(`/products/${id.dress}`).set('X-Forwarded-For', '203.0.113.2').expect(200);
      expect(await views()).toBe(before + 2);
    });
  });

  describe('shop pages and the phone', () => {
    it('shows the shop page without the phone itself', async () => {
      const res = await catalog(`/shops/${sellerA.shopId}`).expect(200);
      expect(res.body).toMatchObject({
        id: sellerA.shopId,
        name: 'Ak Ýol Trade',
        address: 'Aşgabat, «Altyn Asyr», 3-nji hatar',
        hours: '09:00–19:00',
        productCount: 3,
        hasPhone: true,
        logoUrl: null,
      });
      expect(res.body).not.toHaveProperty('phone');
      expect((await catalog(`/shops/${sellerB.shopId}`).expect(200)).body.hasPhone).toBe(false);
    });

    it('gives the phone only to signed-in users', async () => {
      expect((await catalog(`/shops/${sellerA.shopId}/contact`).expect(401)).body.error).toBe('unauthorized');
      const res = await catalog(`/shops/${sellerA.shopId}/contact`).set('Authorization', bearer(buyer)).expect(200);
      expect(res.body).toEqual({ phone: '+99365123123' });
      await catalog(`/shops/${blocked.shopId}/contact`).set('Authorization', bearer(buyer)).expect(404);
    });

    it('stops one account from collecting every phone', async () => {
      const collector = await registerBuyer(ctx, 'Collector');
      for (let i = 0; i < 30; i++) await catalog(`/shops/${sellerB.shopId}/contact`).set('Authorization', bearer(collector)).expect(200);
      const res = await catalog(`/shops/${sellerA.shopId}/contact`).set('Authorization', bearer(collector)).expect(429);
      expect(res.body.error).toBe('too_many_requests');
    });
  });

  describe('home', () => {
    it('gives categories, the newest products and popular shops with goods in one answer', async () => {
      const res = await catalog('/home').expect(200);
      expect(res.body.categories).toHaveLength(8);
      expect(res.body.newProducts.map((p: { id: string }) => p.id)).toEqual(['toy', 'dress', 'case', 'redmi', 'soldOut'].map((k) => id[k]));
      // A shop without products is not "popular"; the blocked, unpaid and pending ones are not shown at all.
      expect(res.body.popularShops.map((s: { name: string }) => s.name)).toEqual(['Ak Ýol Trade', 'Merjen Moda']);
    });
  });
});
