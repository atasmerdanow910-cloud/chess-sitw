import { randomUUID } from 'node:crypto';
import { bearer, createTestApp, makeSeller, registerBuyer, signInOwner, Signed, TestContext } from './helpers';

type Seller = Signed & { shopId: string };

/**
 * Orders: prices from the database, stock reserved at once and returned on cancel, one shop per
 * order, nobody sees other people's orders, statuses move only forward, repeats don't double.
 */
describe('Orders (e2e)', () => {
  let ctx: TestContext;
  let owner: Signed;
  let sellerA: Seller;
  let sellerB: Seller;

  const contact = { customerName: 'Aýna', customerPhone: '+993 65 444555', address: 'Aşgabat, Bitarap Türkmenistan şaýoly 12' };
  const product = async (seller: Signed, body: Record<string, unknown> = {}): Promise<string> =>
    (
      await ctx
        .api()
        .post('/api/v1/seller/products')
        .set('Authorization', bearer(seller))
        .send({ title: 'Чехол', categoryId: 'phones', price: 99.5, stock: 10, ...body })
        .expect(201)
    ).body.id;
  const place = (who: Signed, items: object[], extra: Record<string, unknown> = {}, key?: string) => {
    const req = ctx.api().post('/api/v1/orders').set('Authorization', bearer(who));
    return (key ? req.set('Idempotency-Key', key) : req).send({ ...contact, items, ...extra });
  };
  const stock = async (id: string): Promise<number> => (await ctx.db.pool.query('SELECT stock FROM products WHERE id = $1', [id])).rows[0].stock;
  const move = (seller: Signed, id: string, status: string, reason?: string) =>
    ctx.api().patch(`/api/v1/seller/orders/${id}`).set('Authorization', bearer(seller)).send({ status, ...(reason && { reason }) });

  beforeAll(async () => {
    ctx = await createTestApp();
    owner = await signInOwner(ctx);
    sellerA = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    sellerB = await makeSeller(ctx, owner, 'Merjen Moda');
  });

  afterAll(async () => {
    await ctx.close();
  });

  it('needs an account', async () => {
    expect((await ctx.api().post('/api/v1/orders').send({ ...contact, items: [] }).expect(401)).body.error).toBe('unauthorized');
    await ctx.api().get('/api/v1/orders').expect(401);
  });

  it('places an order with prices from the database, reserves the stock and starts the history', async () => {
    const buyer = await registerBuyer(ctx);
    const phone = await product(sellerA, { title: 'Redmi Note 14', price: 4850.5, stock: 3, colors: ['Синий', 'Чёрный'] });
    const cover = await product(sellerA);
    const res = await place(buyer, [
      { productId: phone, qty: 2, color: 'Синий' },
      { productId: cover, qty: 1 },
    ], { comment: 'Позвоните\nперед доставкой' }).expect(201);
    expect(res.body).toMatchObject({
      status: 'new',
      total: 9800.5,
      itemCount: 3,
      shop: { id: sellerA.shopId, name: 'Ak Ýol Trade' },
      customer: { name: 'Aýna', phone: '+99365444555', address: contact.address, comment: 'Позвоните\nперед доставкой' },
      actions: ['cancelled'],
      cancelledBy: null,
    });
    expect(res.body.number).toBeGreaterThanOrEqual(1001);
    expect(res.body.items[0]).toEqual({ productId: phone, title: 'Redmi Note 14', price: 4850.5, qty: 2, color: 'Синий', size: null, photoUrl: null });
    expect(res.body.events).toEqual([expect.objectContaining({ status: 'new', actor: 'buyer', note: null })]);
    expect(await stock(phone)).toBe(1);
    expect(await stock(cover)).toBe(9);
  });

  it('keeps the price of the moment: a later price change does not touch the order', async () => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA, { price: 100 });
    const order = (await place(buyer, [{ productId: id, qty: 1 }]).expect(201)).body;
    await ctx.api().patch(`/api/v1/seller/products/${id}`).set('Authorization', bearer(sellerA)).send({ price: 150 }).expect(200);
    expect((await ctx.api().get(`/api/v1/orders/${order.id}`).set('Authorization', bearer(buyer)).expect(200)).body.total).toBe(100);
  });

  it.each([
    ['a price', { price: 1 }],
    ['a shop', { shopId: '00000000-0000-4000-8000-000000000000' }],
  ])('does not let the app send %s', async (_name, forged) => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA);
    expect((await place(buyer, [{ productId: id, qty: 1, ...forged }]).expect(400)).body.error).toBe('validation_failed');
    expect((await place(buyer, [{ productId: id, qty: 1 }], forged).expect(400)).body.error).toBe('validation_failed');
  });

  it('takes the goods of one shop per order', async () => {
    const buyer = await registerBuyer(ctx);
    const a = await product(sellerA);
    const b = await product(sellerB);
    const res = await place(buyer, [
      { productId: a, qty: 1 },
      { productId: b, qty: 1 },
    ]).expect(400);
    expect(res.body.error).toBe('one_shop_per_order');
    expect(await stock(a)).toBe(10);
  });

  it('refuses products that are not sold any more', async () => {
    const buyer = await registerBuyer(ctx);
    const hidden = await product(sellerA);
    await ctx.api().patch(`/api/v1/seller/products/${hidden}`).set('Authorization', bearer(sellerA)).send({ visible: false }).expect(200);
    const res = await place(buyer, [{ productId: hidden, qty: 1 }]).expect(409);
    expect(res.body).toMatchObject({ error: 'product_unavailable', productIds: [hidden] });
  });

  it.each([
    ['no colour for a product with colours', { productId: 'phone' }],
    ['a colour the product does not have', { productId: 'phone', color: 'Красный' }],
    ['a size for a product without sizes', { productId: 'phone', color: 'Синий', size: 'XL' }],
  ])('refuses %s', async (_name, item) => {
    const buyer = await registerBuyer(ctx);
    const phone = await product(sellerA, { colors: ['Синий'] });
    const res = await place(buyer, [{ ...item, productId: phone, qty: 1 }]).expect(400);
    expect(res.body.error).toBe('invalid_variant');
  });

  it('refuses more than is in stock, also over several lines of one product', async () => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA, { stock: 3, colors: ['Синий', 'Чёрный'] });
    expect((await place(buyer, [{ productId: id, qty: 4, color: 'Синий' }]).expect(409)).body).toMatchObject({ error: 'out_of_stock', productId: id, available: 3 });
    const res = await place(buyer, [
      { productId: id, qty: 2, color: 'Синий' },
      { productId: id, qty: 2, color: 'Чёрный' },
    ]).expect(409);
    expect(res.body.error).toBe('out_of_stock');
    expect(await stock(id)).toBe(3);
  });

  it('does not let a seller order from their own shop', async () => {
    const id = await product(sellerA);
    expect((await place(sellerA, [{ productId: id, qty: 1 }]).expect(400)).body.error).toBe('own_shop');
  });

  it('wants a Turkmen phone number', async () => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA);
    const res = await place(buyer, [{ productId: id, qty: 1 }], { customerPhone: '+7 900 1234567' }).expect(400);
    expect(res.body).toMatchObject({ error: 'validation_failed', fields: ['customerPhone'] });
  });

  it('makes one order when the app repeats the request with the same key', async () => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA);
    const key = randomUUID();
    const first = await place(buyer, [{ productId: id, qty: 2 }], {}, key).expect(201);
    const again = await place(buyer, [{ productId: id, qty: 2 }], {}, key).expect(200);
    expect(again.body.id).toBe(first.body.id);
    expect(await stock(id)).toBe(8);
    expect((await ctx.api().get('/api/v1/orders').set('Authorization', bearer(buyer)).expect(200)).body.total).toBe(1);
    expect((await place(buyer, [{ productId: id, qty: 1 }], {}, 'not-a-uuid').expect(400)).body.fields).toEqual(['Idempotency-Key']);
  });

  it('gives the last item to exactly one of two buyers ordering at the same moment', async () => {
    const [b1, b2] = await Promise.all([registerBuyer(ctx), registerBuyer(ctx)]);
    const id = await product(sellerA, { stock: 1 });
    const results = await Promise.all([place(b1, [{ productId: id, qty: 1 }]), place(b2, [{ productId: id, qty: 1 }])]);
    expect(results.map((r) => r.status).sort()).toEqual([201, 409]);
    expect(await stock(id)).toBe(0);
  });

  it('shows buyers only their own orders', async () => {
    const [mine, other] = await Promise.all([registerBuyer(ctx), registerBuyer(ctx)]);
    const id = await product(sellerA, { title: 'Пауэрбанк' });
    const order = (await place(mine, [{ productId: id, qty: 2 }]).expect(201)).body;
    await ctx.api().get(`/api/v1/orders/${order.id}`).set('Authorization', bearer(other)).expect(404);
    await ctx.api().post(`/api/v1/orders/${order.id}/cancel`).set('Authorization', bearer(other)).send({}).expect(404);
    expect((await ctx.api().get('/api/v1/orders').set('Authorization', bearer(other)).expect(200)).body).toEqual({ items: [], hasMore: false, total: 0 });
    const list = (await ctx.api().get('/api/v1/orders').set('Authorization', bearer(mine)).expect(200)).body;
    expect(list.items).toHaveLength(1);
    expect(list.items[0]).toMatchObject({ id: order.id, status: 'new', total: 199, itemCount: 2, firstItem: { title: 'Пауэрбанк', photoUrl: null } });
    expect(list.items[0]).not.toHaveProperty('customerName');
  });

  it('shows a shop only its own orders, with the contacts it needs', async () => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA);
    const order = (await place(buyer, [{ productId: id, qty: 1 }]).expect(201)).body;
    await ctx.api().get(`/api/v1/seller/orders/${order.id}`).set('Authorization', bearer(sellerB)).expect(404);
    await move(sellerB, order.id, 'confirmed').expect(404);
    const view = (await ctx.api().get(`/api/v1/seller/orders/${order.id}`).set('Authorization', bearer(sellerA)).expect(200)).body;
    expect(view.customer).toEqual({ name: 'Aýna', phone: '+99365444555', address: contact.address, comment: '' });
    expect(view.actions).toEqual(['confirmed', 'cancelled']);
    const list = (await ctx.api().get('/api/v1/seller/orders?status=new').set('Authorization', bearer(sellerA)).expect(200)).body;
    expect(list.items.find((o: { id: string }) => o.id === order.id)).toMatchObject({ customerName: 'Aýna' });
    await ctx.api().get('/api/v1/seller/orders').set('Authorization', bearer(buyer)).expect(403);
  });

  it('counts the orders waiting for the shop (the badge)', async () => {
    const seller = await makeSeller(ctx, owner, 'Badge Shop');
    const buyer = await registerBuyer(ctx);
    const id = await product(seller);
    expect((await ctx.api().get('/api/v1/seller/orders/summary').set('Authorization', bearer(seller)).expect(200)).body).toEqual({
      new: 0,
      confirmed: 0,
      shipping: 0,
      active: 0,
    });
    const first = (await place(buyer, [{ productId: id, qty: 1 }]).expect(201)).body;
    await place(buyer, [{ productId: id, qty: 1 }]).expect(201);
    await move(seller, first.id, 'confirmed').expect(200);
    expect((await ctx.api().get('/api/v1/seller/orders/summary').set('Authorization', bearer(seller)).expect(200)).body).toEqual({
      new: 1,
      confirmed: 1,
      shipping: 0,
      active: 2,
    });
  });

  it('moves an order forward only, step by step, and keeps the history', async () => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA);
    const order = (await place(buyer, [{ productId: id, qty: 1 }]).expect(201)).body;
    expect((await move(sellerA, order.id, 'delivered').expect(409)).body.error).toBe('invalid_status_change');
    expect((await move(sellerA, order.id, 'confirmed').expect(200)).body.actions).toEqual(['shipping', 'cancelled']);
    await move(sellerA, order.id, 'shipping').expect(200);
    const done = (await move(sellerA, order.id, 'delivered').expect(200)).body;
    expect(done).toMatchObject({ status: 'delivered', actions: [] });
    expect(done.events.map((e: { status: string; actor: string }) => `${e.status}:${e.actor}`)).toEqual([
      'new:buyer',
      'confirmed:seller',
      'shipping:seller',
      'delivered:seller',
    ]);
    await move(sellerA, order.id, 'cancelled', 'Передумал').expect(409);
    expect(await stock(id)).toBe(9);
  });

  it('lets the buyer cancel only while the shop has not confirmed; the goods come back', async () => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA, { stock: 5 });
    const order = (await place(buyer, [{ productId: id, qty: 2 }]).expect(201)).body;
    expect(await stock(id)).toBe(3);
    const cancelled = (await ctx.api().post(`/api/v1/orders/${order.id}/cancel`).set('Authorization', bearer(buyer)).send({ reason: 'Нашёл дешевле' }).expect(200))
      .body;
    expect(cancelled).toMatchObject({ status: 'cancelled', cancelledBy: 'buyer', cancelReason: 'Нашёл дешевле', actions: [] });
    expect(await stock(id)).toBe(5);

    const confirmed = (await place(buyer, [{ productId: id, qty: 1 }]).expect(201)).body;
    await move(sellerA, confirmed.id, 'confirmed').expect(200);
    expect((await ctx.api().post(`/api/v1/orders/${confirmed.id}/cancel`).set('Authorization', bearer(buyer)).send({}).expect(409)).body.error).toBe(
      'invalid_status_change',
    );
  });

  it('lets the shop cancel before delivery, with a reason; the goods come back', async () => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA, { stock: 4 });
    const order = (await place(buyer, [{ productId: id, qty: 3 }]).expect(201)).body;
    await move(sellerA, order.id, 'confirmed').expect(200);
    expect((await move(sellerA, order.id, 'cancelled').expect(400)).body.fields).toEqual(['reason']);
    const cancelled = (await move(sellerA, order.id, 'cancelled', 'Товар закончился на складе').expect(200)).body;
    expect(cancelled).toMatchObject({ status: 'cancelled', cancelledBy: 'seller', cancelReason: 'Товар закончился на складе' });
    expect(cancelled.events.at(-1)).toMatchObject({ status: 'cancelled', actor: 'seller', note: 'Товар закончился на складе' });
    expect(await stock(id)).toBe(4);
  });

  it('keeps at most 10 orders waiting for shops per buyer', async () => {
    const buyer = await registerBuyer(ctx);
    const id = await product(sellerA, { stock: 100 });
    for (let i = 0; i < 10; i++) await place(buyer, [{ productId: id, qty: 1 }]).expect(201);
    expect((await place(buyer, [{ productId: id, qty: 1 }]).expect(429)).body.error).toBe('too_many_open_orders');
  });

  it('stops a blocked shop: its goods cannot be ordered and it cannot move orders', async () => {
    const seller = await makeSeller(ctx, owner, 'Soon Blocked');
    const buyer = await registerBuyer(ctx);
    const id = await product(seller);
    const order = (await place(buyer, [{ productId: id, qty: 1 }]).expect(201)).body;
    await ctx.db.pool.query("UPDATE shops SET status = 'blocked' WHERE id = $1", [seller.shopId]);
    expect((await move(seller, order.id, 'confirmed').expect(403)).body.error).toBe('shop_blocked');
    expect((await place(buyer, [{ productId: id, qty: 1 }]).expect(409)).body.error).toBe('product_unavailable');
    // The buyer can still cancel the order that waits.
    await ctx.api().post(`/api/v1/orders/${order.id}/cancel`).set('Authorization', bearer(buyer)).send({}).expect(200);
  });
});
