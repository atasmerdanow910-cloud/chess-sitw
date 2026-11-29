import { bearer, createTestApp, makeSeller, registerBuyer, signInOwner, Signed, TestContext } from './helpers';

/** Saved products: only for signed-in users, private to each of them, only for products in the catalog. */
describe('Favorites (e2e)', () => {
  let ctx: TestContext;
  let seller: Signed & { shopId: string };
  let ayna: Signed;
  let merdan: Signed;
  const id: Record<string, string> = {};

  const fav = (who: Signed | null, method: 'get' | 'put' | 'delete', path = '') => {
    const req = ctx.api()[method](`/api/v1/favorites${path}`);
    return who ? req.set('Authorization', bearer(who)) : req;
  };
  const savedIds = async (who: Signed) => (await fav(who, 'get', '/ids').expect(200)).body.ids;
  const add = async (title: string) =>
    (await ctx.api().post('/api/v1/seller/products').set('Authorization', bearer(seller)).send({ title, categoryId: 'phones', price: 100, stock: 5 }).expect(201))
      .body.id as string;
  const setVisible = (productId: string, visible: boolean) =>
    ctx.api().patch(`/api/v1/seller/products/${productId}`).set('Authorization', bearer(seller)).send({ visible }).expect(200);

  beforeAll(async () => {
    ctx = await createTestApp();
    seller = await makeSeller(ctx, await signInOwner(ctx), 'Ak Ýol Trade');
    ayna = await registerBuyer(ctx, 'Aýna');
    merdan = await registerBuyer(ctx, 'Merdan');
    id.phone = await add('Redmi Note 14');
    id.case = await add('Чехол');
    id.hidden = await add('Скрытый');
    await setVisible(id.hidden, false);
  });

  afterAll(async () => {
    await ctx.close();
  });

  it('needs an account', async () => {
    await fav(null, 'get').expect(401);
    await fav(null, 'get', '/ids').expect(401);
    await fav(null, 'put', `/${id.phone}`).expect(401);
    await fav(null, 'delete', `/${id.phone}`).expect(401);
  });

  it('saves, lists and removes; doing it twice changes nothing', async () => {
    await fav(ayna, 'put', `/${id.phone}`).expect(204);
    await fav(ayna, 'put', `/${id.phone}`).expect(204);
    expect(await savedIds(ayna)).toEqual([id.phone]);
    const list = (await fav(ayna, 'get').expect(200)).body.items;
    expect(list).toHaveLength(1);
    expect(list[0]).toMatchObject({ id: id.phone, title: 'Redmi Note 14', price: 100, shop: { name: 'Ak Ýol Trade' } });
    await fav(ayna, 'delete', `/${id.phone}`).expect(204);
    await fav(ayna, 'delete', `/${id.phone}`).expect(204);
    expect(await savedIds(ayna)).toEqual([]);
  });

  it('saves only products that are in the catalog', async () => {
    await fav(ayna, 'put', `/${id.hidden}`).expect(404);
    await fav(ayna, 'put', '/00000000-0000-4000-8000-000000000000').expect(404);
    expect((await fav(ayna, 'put', '/abc').expect(404)).body.error).toBe('not_found');
  });

  it('keeps every list private', async () => {
    await fav(ayna, 'put', `/${id.phone}`).expect(204);
    await fav(merdan, 'put', `/${id.case}`).expect(204);
    // Merdan "removing" Aýna's product only touches his own list.
    await fav(merdan, 'delete', `/${id.phone}`).expect(204);
    expect(await savedIds(ayna)).toEqual([id.phone]);
    expect(await savedIds(merdan)).toEqual([id.case]);
  });

  it('shows the newest saved first', async () => {
    await fav(ayna, 'put', `/${id.case}`).expect(204);
    expect((await fav(ayna, 'get').expect(200)).body.items.map((p: { id: string }) => p.id)).toEqual([id.case, id.phone]);
  });

  it('hides a product the shop hid, and brings it back when it is shown again', async () => {
    await setVisible(id.case, false);
    expect(await savedIds(ayna)).toEqual([id.phone]);
    await setVisible(id.case, true);
    expect(new Set(await savedIds(ayna))).toEqual(new Set([id.phone, id.case]));
  });

  it('stops at 500 saved products', async () => {
    const collector = await registerBuyer(ctx, 'Collector');
    // 500 products and 500 favorites straight in the database: the limit is what is tested here.
    await ctx.db.pool.query(
      `WITH p AS (
         INSERT INTO products (shop_id, category_id, title, price_tenge, stock)
         SELECT $1, 'phones', 'Bulk ' || g, 100, 1 FROM generate_series(1, 500) g RETURNING id
       )
       INSERT INTO favorites (user_id, product_id) SELECT $2, id FROM p`,
      [seller.shopId, collector.user.id],
    );
    const res = await fav(collector, 'put', `/${id.phone}`).expect(400);
    expect(res.body.error).toBe('too_many_favorites');
  });
});
