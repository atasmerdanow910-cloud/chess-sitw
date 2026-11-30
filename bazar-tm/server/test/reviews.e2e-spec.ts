import { PushMessage, PushSender, PushService, SendResult } from '../src/push/push.service';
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

async function until(check: () => boolean, ms = 3000): Promise<void> {
  const end = Date.now() + ms;
  while (!check()) {
    if (Date.now() > end) throw new Error('condition not met in time');
    await new Promise((r) => setTimeout(r, 20));
  }
}

type Seller = Signed & { shopId: string };
const contact = { customerName: 'Aýna', customerPhone: '+993 65 444555', address: 'Aşgabat, Bitarap Türkmenistan şaýoly 12' };

/**
 * Reviews (day 8): only the buyer of a delivered order writes one, once, within 30 days; it is
 * public at once; the shop answers once; ratings follow; a complaint hides a review.
 */
describe('Reviews and ratings (e2e)', () => {
  let ctx: TestContext;
  let sender: FakeSender;
  let owner: Signed;
  let shop: Seller;
  let otherShop: Seller;
  let ayna: Signed;
  let merdan: Signed;
  let caseId: string;
  let cableId: string;
  let firstOrder: string;

  const api = () => ctx.api();
  const as = (who: Signed) => ({
    get: (url: string) => api().get(`/api/v1${url}`).set('Authorization', bearer(who)),
    put: (url: string, body: object) => api().put(`/api/v1${url}`).set('Authorization', bearer(who)).send(body),
    post: (url: string, body: object = {}) => api().post(`/api/v1${url}`).set('Authorization', bearer(who)).send(body),
    patch: (url: string, body: object) => api().patch(`/api/v1${url}`).set('Authorization', bearer(who)).send(body),
  });
  const product = async (seller: Signed, title: string) =>
    (await as(seller).post('/seller/products', { title, categoryId: 'phones', price: 50, stock: 20 }).expect(201)).body.id as string;
  /** Orders and gets it handed over. */
  const delivered = async (buyer: Signed, items: Array<{ productId: string; qty: number }>, seller: Signed = shop): Promise<string> => {
    const order = (await as(buyer).post('/orders', { ...contact, items }).expect(201)).body;
    for (const status of ['confirmed', 'shipping', 'delivered']) await as(seller).patch(`/seller/orders/${order.id}`, { status }).expect(200);
    return order.id;
  };
  const rating = async (path: string) => (await api().get(`/api/v1/catalog${path}`).expect(200)).body.rating;

  beforeAll(async () => {
    sender = new FakeSender();
    ctx = await createTestApp({}, { pushSender: sender });
    owner = await signInOwner(ctx);
    shop = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    otherShop = await makeSeller(ctx, owner, 'Merjen Moda');
    ayna = await registerBuyer(ctx, 'Aýna Orazowa');
    merdan = await registerBuyer(ctx, 'Merdan');
    caseId = await product(shop, 'Чехол');
    cableId = await product(shop, 'Кабель');
    await as(shop).put('/devices/current', { platform: 'android', pushToken: 'shop-phone' }).expect(200);
    await as(ayna).put('/devices/current', { platform: 'android', pushToken: 'ayna-phone' }).expect(200);
  });

  afterAll(async () => {
    await ctx.close();
  });

  it('lets only the buyer of a delivered order write a review, once, within 30 days', async () => {
    const waiting = (await as(ayna).post('/orders', { ...contact, items: [{ productId: caseId, qty: 1 }] }).expect(201)).body;
    expect((await as(ayna).put(`/orders/${waiting.id}/review`, { rating: 5 }).expect(409)).body.error).toBe('review_not_allowed');
    expect((await as(ayna).get(`/orders/${waiting.id}`).expect(200)).body).toMatchObject({ review: null, canReview: false });

    firstOrder = await delivered(ayna, [{ productId: caseId, qty: 2 }]);
    expect((await as(ayna).get(`/orders/${firstOrder}`).expect(200)).body).toMatchObject({ review: null, canReview: true });
    await as(merdan).put(`/orders/${firstOrder}/review`, { rating: 1 }).expect(404);
    await as(shop).put(`/orders/${firstOrder}/review`, { rating: 1 }).expect(404);
    for (const wrong of [{ rating: 0 }, { rating: 6 }, { rating: 4.5 }, { rating: 5, text: 'x'.repeat(1001) }, { rating: 5, text: 'a\u0007b' }, {}]) {
      await as(ayna).put(`/orders/${firstOrder}/review`, wrong).expect(400);
    }

    const written = (await as(ayna).put(`/orders/${firstOrder}/review`, { rating: 5, text: '  Отличный чехол, привезли быстро  ' }).expect(200)).body;
    expect(written).toMatchObject({ rating: 5, text: 'Отличный чехол, привезли быстро', author: 'Aýna O.', products: ['Чехол'], reply: null, edited: false, canEdit: true });
    const reviewPush = () => sender.to('shop-phone').find((m) => m.title.startsWith('Новый отзыв'));
    await until(() => reviewPush() !== undefined);
    expect(reviewPush()).toMatchObject({ title: 'Новый отзыв: ★★★★★', data: { type: 'reviews' } });
    // The text of the review does not go through Google.
    expect(JSON.stringify(sender.to('shop-phone'))).not.toContain('Отличный');

    // Changed while the shop has not answered: one review, the new stars count.
    const changed = (await as(ayna).put(`/orders/${firstOrder}/review`, { rating: 4, text: 'Хороший чехол' }).expect(200)).body;
    expect(changed).toMatchObject({ id: written.id, rating: 4, edited: true });
    expect((await as(ayna).get(`/orders/${firstOrder}`).expect(200)).body).toMatchObject({ review: { id: written.id, rating: 4 }, canReview: false });
    expect(await rating(`/shops/${shop.shopId}`)).toEqual({ average: 4, count: 1 });

    // Too late: delivered 31 days ago.
    const old = await delivered(ayna, [{ productId: cableId, qty: 1 }]);
    await ctx.db.pool.query("UPDATE order_events SET created_at = now() - interval '31 days' WHERE order_id = $1 AND status = 'delivered'", [old]);
    expect((await as(ayna).get(`/orders/${old}`).expect(200)).body.canReview).toBe(false);
    expect((await as(ayna).put(`/orders/${old}/review`, { rating: 1 }).expect(409)).body.error).toBe('review_not_allowed');
  });

  it('lets the shop answer once; then the buyer cannot change the review', async () => {
    const mine = (await as(shop).get('/seller/reviews').expect(200)).body;
    expect(mine).toMatchObject({ unanswered: 1, rating: { average: 4, count: 1 } });
    const review = mine.items[0];
    expect(review).toMatchObject({ orderId: firstOrder, hidden: false, canReply: true, author: 'Aýna O.' });
    expect(JSON.stringify(mine)).not.toContain('444555');

    await as(otherShop).post(`/seller/reviews/${review.id}/reply`, { text: 'Чужой ответ' }).expect(404);
    await as(ayna).post(`/seller/reviews/${review.id}/reply`, { text: 'Сам себе' }).expect(403);
    await as(shop).post(`/seller/reviews/${review.id}/reply`, { text: '   ' }).expect(400);
    const answered = (await as(shop).post(`/seller/reviews/${review.id}/reply`, { text: 'Спасибо, ждём снова!' }).expect(200)).body;
    expect(answered).toMatchObject({ reply: { text: 'Спасибо, ждём снова!' }, canReply: false });
    expect((await as(shop).post(`/seller/reviews/${review.id}/reply`, { text: 'Ещё раз' }).expect(409)).body.error).toBe('already_replied');
    const replyPush = () => sender.to('ayna-phone').find((m) => m.body === 'Магазин ответил на ваш отзыв');
    await until(() => replyPush() !== undefined);
    expect(replyPush()).toMatchObject({ title: 'Ak Ýol Trade', data: { type: 'order', orderId: firstOrder } });

    expect((await as(ayna).put(`/orders/${firstOrder}/review`, { rating: 1 }).expect(409)).body.error).toBe('review_locked');
    expect((await as(ayna).get(`/orders/${firstOrder}`).expect(200)).body.review).toMatchObject({ reply: { text: 'Спасибо, ждём снова!' }, canEdit: false });
    expect((await as(shop).get('/seller/reviews?unanswered=true').expect(200)).body.items).toEqual([]);
  });

  it('shows ratings and reviews in the catalog for everyone, newest first', async () => {
    const second = await delivered(merdan, [
      { productId: caseId, qty: 1 },
      { productId: cableId, qty: 1 },
    ]);
    await as(merdan).put(`/orders/${second}/review`, { rating: 2, text: 'Кабель не заряжает' }).expect(200);

    expect(await rating(`/shops/${shop.shopId}`)).toEqual({ average: 3, count: 2 });
    expect(await rating(`/products/${caseId}`)).toEqual({ average: 3, count: 2 });
    expect(await rating(`/products/${cableId}`)).toEqual({ average: 2, count: 1 });
    const tiles = (await api().get(`/api/v1/catalog/products?shopId=${shop.shopId}`).expect(200)).body.items as Array<{ id: string; rating: unknown }>;
    expect(tiles.find((t) => t.id === caseId)?.rating).toEqual({ average: 3, count: 2 });

    const shopReviews = (await api().get(`/api/v1/catalog/shops/${shop.shopId}/reviews`).expect(200)).body;
    expect(shopReviews.summary).toEqual({ average: 3, count: 2, stars: [0, 1, 0, 1, 0] });
    expect(shopReviews.items.map((r: { author: string }) => r.author)).toEqual(['Merdan', 'Aýna O.']);
    expect(shopReviews.items[0]).toMatchObject({ rating: 2, products: ['Чехол', 'Кабель'], reply: null });
    expect(shopReviews.items[1]).toMatchObject({ reply: { text: 'Спасибо, ждём снова!' } });
    expect(JSON.stringify(shopReviews)).not.toMatch(/444555|\+993/);

    const cableReviews = (await api().get(`/api/v1/catalog/products/${cableId}/reviews`).expect(200)).body;
    expect(cableReviews.items.map((r: { rating: number }) => r.rating)).toEqual([2]);
    expect(cableReviews.summary).toEqual({ average: 2, count: 1 });
    const page2 = (await api().get(`/api/v1/catalog/shops/${shop.shopId}/reviews?limit=1&offset=1`).expect(200)).body;
    expect(page2).toMatchObject({ hasMore: false });
    expect(page2.summary).toBeUndefined();
  });

  it('hides a reported review: it stops counting, buyers no longer see it, the shop sees why', async () => {
    const shopReviews = (await api().get(`/api/v1/catalog/shops/${shop.shopId}/reviews`).expect(200)).body;
    const unfair = shopReviews.items.find((r: { author: string }) => r.author === 'Merdan');
    await as(shop).post('/reports', { targetType: 'review', targetId: unfair.id, reason: 'wrong_info', note: 'Кабель был исправен' }).expect(204);

    const list = (await as(owner).get('/admin/reports').expect(200)).body.items as Array<{ id: string; targetId: string }>;
    const report = list.find((r) => r.targetId === unfair.id)!;
    expect(report).toMatchObject({
      targetType: 'review',
      target: { review: { rating: 2, text: 'Кабель не заряжает', hidden: false }, shop: { id: shop.shopId }, user: { id: merdan.user.id } },
      actions: ['dismiss', 'hide_review', 'block_user'],
    });
    expect((await as(owner).post(`/admin/reports/${report.id}/resolve`, { action: 'hide_review', note: 'Недостоверный отзыв' }).expect(200)).body.resolution).toBe(
      'review_hidden',
    );

    expect(await rating(`/shops/${shop.shopId}`)).toEqual({ average: 4, count: 1 });
    expect(await rating(`/products/${cableId}`)).toEqual({ average: null, count: 0 });
    const left = (await api().get(`/api/v1/catalog/shops/${shop.shopId}/reviews`).expect(200)).body;
    expect(left.items.map((r: { id: string }) => r.id)).not.toContain(unfair.id);
    const mine = (await as(shop).get('/seller/reviews').expect(200)).body.items as Array<{ id: string; hidden: boolean; canReply: boolean }>;
    expect(mine.find((r) => r.id === unfair.id)).toMatchObject({ hidden: true, canReply: false });
    // Already dealt with: no new complaints about it.
    await as(otherShop).post('/reports', { targetType: 'review', targetId: unfair.id, reason: 'spam' }).expect(404);
    const audit = await ctx.db.pool.query("SELECT actor_user_id FROM audit_log WHERE action = 'review.hide' AND target_id = $1", [unfair.id]);
    expect(audit.rows).toEqual([{ actor_user_id: owner.user.id }]);
  });

  it('does not show the reviews of a shop that left the catalog', async () => {
    await as(owner).patch(`/admin/shops/${shop.shopId}`, { status: 'blocked' }).expect(200);
    await api().get(`/api/v1/catalog/shops/${shop.shopId}/reviews`).expect(404);
    await api().get(`/api/v1/catalog/products/${caseId}/reviews`).expect(404);
    await as(owner).patch(`/admin/shops/${shop.shopId}`, { status: 'active' }).expect(200);
    await api().get(`/api/v1/catalog/shops/not-an-id/reviews`).expect(404);
  });

  afterEach(() => ctx.app.get(PushService).resetThrottle());
});
