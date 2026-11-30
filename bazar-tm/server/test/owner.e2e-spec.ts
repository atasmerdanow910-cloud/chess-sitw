import { randomUUID } from 'node:crypto';
import { stat } from 'node:fs/promises';
import { join } from 'node:path';
import sharp from 'sharp';
import { addMonths } from '../src/admin/platform.service';
import { RemindersService } from '../src/admin/reminders.service';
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
const HOUR = 3600_000;
const DAY = 24 * HOUR;

/**
 * The owner's panel (day 7): only the owner gets in; payments move the paid period and can be
 * undone; an unpaid shop stays visible for the grace days, then hides; plan limits; complaints
 * with a short piece of the chat; categories; banners; figures; payment reminders.
 */
describe('Owner panel and subscriptions (e2e)', () => {
  let ctx: TestContext;
  let sender: FakeSender;
  let owner: Signed;
  let buyer: Signed;
  let seller: Seller;
  let other: Seller;

  const api = () => ctx.api();
  const get = (who: Signed, url: string) => api().get(`/api/v1${url}`).set('Authorization', bearer(who));
  const post = (who: Signed, url: string, body: object = {}) => api().post(`/api/v1${url}`).set('Authorization', bearer(who)).send(body);
  const patch = (who: Signed, url: string, body: object) => api().patch(`/api/v1${url}`).set('Authorization', bearer(who)).send(body);
  const del = (who: Signed, url: string) => api().delete(`/api/v1${url}`).set('Authorization', bearer(who));
  const add = async (who: Signed, body: object = {}): Promise<string> =>
    (await post(who, '/seller/products', { title: 'Чехол', categoryId: 'phones', price: 99.5, stock: 10, ...body }).expect(201)).body.id;
  /** Moves the end of the paid period, relative to the database clock (e.g. '-1 day'). */
  const paidFor = (shopId: string, interval: string) =>
    ctx.db.pool.query('UPDATE shops SET subscription_until = now() + $2::interval, reminded_at = NULL WHERE id = $1', [shopId, interval]);
  const audit = async (action: string, targetId?: string) =>
    (
      await ctx.db.pool.query('SELECT actor_user_id, meta FROM audit_log WHERE action = $1 AND ($2::text IS NULL OR target_id = $2)', [action, targetId ?? null])
    ).rows as Array<{ actor_user_id: string; meta: Record<string, unknown> }>;
  const inCatalog = async (productId: string) => (await api().get(`/api/v1/catalog/products/${productId}`)).status === 200;

  beforeAll(async () => {
    sender = new FakeSender();
    ctx = await createTestApp({}, { pushSender: sender });
    owner = await signInOwner(ctx);
    buyer = await registerBuyer(ctx, 'Aýna');
    seller = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    other = await makeSeller(ctx, owner, 'Merjen Moda');
  });

  afterAll(async () => {
    await ctx.close();
  });

  describe('who gets in', () => {
    it('lets only the owner in', async () => {
      const urls = [
        '/admin/shops',
        `/admin/shops/${seller.shopId}`,
        '/admin/plans',
        '/admin/settings',
        '/admin/stats',
        '/admin/reports',
        '/admin/categories',
        '/admin/banners',
        '/admin/products/hidden',
      ];
      for (const url of urls) {
        await api().get(`/api/v1${url}`).expect(401);
        await get(buyer, url).expect(403);
        await get(seller, url).expect(403);
        await get(owner, url).expect(200);
      }
      // A seller can't pay for themselves, change prices or unblock their shop.
      await post(seller, `/admin/shops/${seller.shopId}/payments`, { planId: 'pro', months: 12, amount: 1, method: 'cash' }).expect(403);
      await patch(seller, `/admin/shops/${seller.shopId}`, { status: 'active', planId: 'pro' }).expect(403);
      await patch(seller, '/admin/plans/pro', { price: 1 }).expect(403);
      await patch(seller, '/admin/settings', { graceDays: 30 }).expect(403);
      await post(buyer, '/admin/categories', { nameRu: 'X', nameTk: 'X' }).expect(403);
      await get(owner, '/admin/shops/not-an-id').expect(404);
    });
  });

  describe('tariffs and settings', () => {
    it('keeps the tariffs of the spec in the database and lets the owner change them', async () => {
      const plans = (await get(owner, '/admin/plans').expect(200)).body.items as Array<Record<string, unknown>>;
      expect(plans.map((p) => [p.id, p.price, p.productLimit, p.priority])).toEqual([
        ['trial', 0, 50, false],
        ['start', 100, 50, false],
        ['business', 200, 300, false],
        ['pro', 350, null, true],
      ]);
      expect((await patch(owner, '/admin/plans/start', { price: 120.5, productLimit: 60 }).expect(200)).body).toMatchObject({ id: 'start', price: 120.5, productLimit: 60 });
      // Sellers see the new price.
      const forSeller = (await get(seller, '/seller/plans').expect(200)).body.items as Array<{ id: string; price: number }>;
      expect(forSeller.find((p) => p.id === 'start')?.price).toBe(120.5);

      expect((await patch(owner, '/admin/plans/trial', { isActive: false }).expect(400)).body.fields).toEqual(['isActive']);
      await patch(owner, '/admin/plans/start', { price: -1 }).expect(400);
      await patch(owner, '/admin/plans/start', { productLimit: 0 }).expect(400);
      await patch(owner, '/admin/plans/gold', { price: 1 }).expect(404);
      await patch(owner, '/admin/plans/start', { price: 100, productLimit: 50 }).expect(200);
      expect(await audit('plan.update', 'start')).toHaveLength(2);
    });

    it("keeps the owner's day 7 decisions as settings; a new trader gets the trial length set there", async () => {
      expect((await get(owner, '/admin/settings').expect(200)).body).toEqual({
        graceDays: 3,
        reminderDays: 5,
        trialDays: 30,
        founderPrice: 50,
        founderMonths: 3,
        founderSlots: 30,
      });
      await patch(owner, '/admin/settings', { graceDays: 31 }).expect(400);
      await patch(owner, '/admin/settings', { reminderDays: 0 }).expect(400);
      expect((await patch(owner, '/admin/settings', { trialDays: 14 }).expect(200)).body.trialDays).toBe(14);

      const fresh = await makeSeller(ctx, owner, 'Täze Dükan');
      const shop = (await get(fresh, '/seller/shop').expect(200)).body;
      expect(shop.plan).toMatchObject({ id: 'trial', productLimit: 50 });
      expect(shop.subscription.state).toBe('paid');
      const days = (Date.parse(shop.subscription.paidUntil) - Date.now()) / DAY;
      expect(days).toBeGreaterThan(13.9);
      expect(days).toBeLessThan(14.1);
      await patch(owner, '/admin/settings', { trialDays: 30 }).expect(200);
      expect(await audit('settings.update')).toHaveLength(2);
    });
  });

  describe('payments', () => {
    it('adds the paid months to the end of the paid period and moves the shop to the paid plan', async () => {
      await paidFor(seller.shopId, '10 days');
      const before = (await get(owner, `/admin/shops/${seller.shopId}`).expect(200)).body;
      const end = new Date(before.subscription.paidUntil);

      const first = (await post(owner, `/admin/shops/${seller.shopId}/payments`, { planId: 'business', months: 1, amount: 200, method: 'cash', note: 'Наличными на рынке' }).expect(201))
        .body;
      expect(first).toMatchObject({ plan: { id: 'business' }, subscription: { state: 'paid' } });
      expect(first.subscription.paidUntil).toBe(addMonths(end, 1).toISOString());
      expect(first.payments[0]).toMatchObject({ planId: 'business', months: 1, amount: 200, method: 'cash', note: 'Наличными на рынке', cancelled: false });

      const second = (await post(owner, `/admin/shops/${seller.shopId}/payments`, { planId: 'business', months: 2, amount: 400, method: 'transfer' }).expect(201)).body;
      expect(second.subscription.paidUntil).toBe(addMonths(addMonths(end, 1), 2).toISOString());
      expect(second.payments.map((p: { amount: number }) => p.amount)).toEqual([400, 200]);

      // Only the latest payment can be cancelled; cancelling puts the period back.
      expect((await del(owner, `/admin/shops/${seller.shopId}/payments/${first.payments[0].id}`).expect(409)).body.error).toBe('payment_not_latest');
      const back = (await del(owner, `/admin/shops/${seller.shopId}/payments/${second.payments[0].id}`).expect(200)).body;
      expect(back.subscription.paidUntil).toBe(first.subscription.paidUntil);
      expect(back.payments[0]).toMatchObject({ id: second.payments[0].id, cancelled: true });
      await del(owner, `/admin/shops/${seller.shopId}/payments/${randomUUID()}`).expect(409);

      expect(await audit('shop.payment', seller.shopId)).toHaveLength(2);
      const [cancel] = await audit('shop.payment_cancel', seller.shopId);
      expect(cancel).toMatchObject({ actor_user_id: owner.user.id, meta: { paymentId: second.payments[0].id } });
      // The seller sees the paid plan and date in their panel.
      expect((await get(seller, '/seller/shop').expect(200)).body).toMatchObject({ plan: { id: 'business', productLimit: 300 }, subscription: { paidUntil: first.subscription.paidUntil } });
    });

    it('counts from today when the paid period already ended', async () => {
      await paidFor(other.shopId, '-20 days');
      const res = (await post(owner, `/admin/shops/${other.shopId}/payments`, { planId: 'start', months: 1, amount: 50, method: 'cash', note: 'Цена основателя' }).expect(201)).body;
      const expected = addMonths(new Date(), 1).getTime();
      expect(Math.abs(Date.parse(res.subscription.paidUntil) - expected)).toBeLessThan(60_000);
      expect(res.subscription.state).toBe('paid');
    });

    it('refuses wrong payments', async () => {
      const pay = (body: object) => post(owner, `/admin/shops/${other.shopId}/payments`, { planId: 'start', months: 1, amount: 100, method: 'cash', ...body });
      for (const wrong of [{ months: 0 }, { months: 25 }, { amount: -1 }, { amount: 1.005 }, { method: 'card' }, { note: 'a'.repeat(301) }, { planId: 'START!' }]) {
        await pay(wrong).expect(400);
      }
      await pay({ planId: 'gold' }).expect(404);
      await patch(owner, '/admin/plans/business', { isActive: false }).expect(200);
      await pay({ planId: 'business' }).expect(400);
      await patch(owner, '/admin/plans/business', { isActive: true }).expect(200);
      await post(owner, `/admin/shops/${randomUUID()}/payments`, { planId: 'start', months: 1, amount: 100, method: 'cash' }).expect(404);
    });

    it('gives founder places only up to the number in the settings', async () => {
      await patch(owner, '/admin/settings', { founderSlots: 1 }).expect(200);
      expect((await patch(owner, `/admin/shops/${seller.shopId}`, { founder: true }).expect(200)).body.founder).toBe(true);
      expect((await patch(owner, `/admin/shops/${other.shopId}`, { founder: true }).expect(409)).body.error).toBe('founder_slots_full');
      await patch(owner, `/admin/shops/${seller.shopId}`, { founder: false }).expect(200);
      await patch(owner, `/admin/shops/${other.shopId}`, { founder: true }).expect(200);
      expect((await get(owner, '/admin/shops').expect(200)).body.founders).toBe(1);
      await patch(owner, `/admin/shops/${other.shopId}`, { founder: false }).expect(200);
      await patch(owner, '/admin/settings', { founderSlots: 30 }).expect(200);
    });
  });

  describe('shops, grace days and blocking', () => {
    it('lists shops with their paying state and finds them by state and by name', async () => {
      const grace = await makeSeller(ctx, owner, 'Льготный');
      const gone = await makeSeller(ctx, owner, 'Скрытый');
      await paidFor(seller.shopId, '60 days');
      await paidFor(other.shopId, '3 days');
      await paidFor(grace.shopId, '-1 day');
      await paidFor(gone.shopId, '-10 days');
      const states = async (state: string) =>
        ((await get(owner, `/admin/shops?state=${state}&limit=100`).expect(200)).body.items as Array<{ id: string }>).map((s) => s.id);
      expect(await states('paid')).toContain(seller.shopId);
      expect(await states('ending')).toEqual([other.shopId]);
      expect(await states('grace')).toEqual([grace.shopId]);
      expect(await states('expired')).toEqual([gone.shopId]);
      await get(owner, '/admin/shops?state=lost').expect(400);

      const found = (await get(owner, `/admin/shops?search=${encodeURIComponent('мерджен')}`).expect(200)).body;
      expect(found.total).toBe(0);
      const merjen = (await get(owner, '/admin/shops?search=Merjen').expect(200)).body;
      expect(merjen.items.map((s: { name: string }) => s.name)).toEqual(['Merjen Moda']);
      expect(merjen.items[0]).toMatchObject({ owner: { id: other.user.id }, subscription: { state: 'ending', daysLeft: 3 }, productCount: 0 });
      // Searching for % or _ finds them as typed, not as patterns.
      expect((await get(owner, '/admin/shops?search=%25').expect(200)).body.total).toBe(0);
    });

    it('keeps an unpaid shop in the catalog for the grace days with a warning for the seller, then hides it', async () => {
      const shop = await makeSeller(ctx, owner, 'Ýagşy Söwda');
      const productId = await add(shop, { title: 'Термос' });
      await paidFor(shop.shopId, '-1 day');
      expect(await inCatalog(productId)).toBe(true);
      expect((await get(shop, '/seller/shop').expect(200)).body.subscription).toMatchObject({ state: 'grace', daysLeft: 2 });

      await paidFor(shop.shopId, '-4 days');
      expect(await inCatalog(productId)).toBe(false);
      await api().get(`/api/v1/catalog/shops/${shop.shopId}`).expect(404);
      expect((await get(shop, '/seller/shop').expect(200)).body.subscription).toMatchObject({ state: 'expired', daysLeft: 0 });
      // Nothing is deleted: the seller still has the product, and paying brings it back.
      expect((await get(shop, `/seller/products/${productId}`).expect(200)).body.title).toBe('Термос');
      await post(owner, `/admin/shops/${shop.shopId}/payments`, { planId: 'start', months: 1, amount: 100, method: 'cash' }).expect(201);
      expect(await inCatalog(productId)).toBe(true);
    });

    it('blocks a shop at once and unblocks it', async () => {
      const productId = await add(other, { title: 'Платье' });
      await paidFor(other.shopId, '30 days');
      expect((await patch(owner, `/admin/shops/${other.shopId}`, { status: 'blocked' }).expect(200)).body.subscription.state).toBe('blocked');
      expect(await inCatalog(productId)).toBe(false);
      expect((await get(other, '/seller/shop').expect(200)).body.subscription.state).toBe('blocked');
      expect((await patch(owner, `/admin/shops/${other.shopId}`, { status: 'active' }).expect(200)).body.subscription.state).toBe('paid');
      expect(await inCatalog(productId)).toBe(true);
      expect(await audit('shop.block', other.shopId)).toHaveLength(1);
      expect(await audit('shop.unblock', other.shopId)).toHaveLength(1);
      await patch(owner, `/admin/shops/${other.shopId}`, { status: 'pending' }).expect(400);
      await patch(owner, `/admin/shops/${other.shopId}`, { planId: 'gold' }).expect(404);
    });
  });

  describe('plan limits', () => {
    it('stops new products at the plan limit; a deleted one frees a place; Pro has no limit', async () => {
      await patch(owner, '/admin/plans/trial', { productLimit: 2 }).expect(200);
      const shop = await makeSeller(ctx, owner, 'Kiçi Dükan');
      const first = await add(shop);
      await add(shop);
      expect((await post(shop, '/seller/products', { title: 'Третий', categoryId: 'phones', price: 1, stock: 1 }).expect(403)).body).toMatchObject({
        error: 'plan_limit',
        limit: 2,
        planId: 'trial',
      });
      await del(shop, `/seller/products/${first}`).expect(204);
      await add(shop);
      await patch(owner, `/admin/shops/${shop.shopId}`, { planId: 'pro' }).expect(200);
      await add(shop);
      expect((await get(shop, '/seller/shop').expect(200)).body).toMatchObject({ productCount: 3, plan: { id: 'pro', productLimit: null } });
      await patch(owner, '/admin/plans/trial', { productLimit: 50 }).expect(200);
    });

    it('puts Pro shops first among the popular', async () => {
      const top = await makeSeller(ctx, owner, 'Pro Dükan');
      await add(top);
      await patch(owner, `/admin/shops/${top.shopId}`, { planId: 'pro' }).expect(200);
      const shops = (await api().get('/api/v1/catalog/shops?sort=popular').expect(200)).body.items as Array<{ id: string }>;
      expect(shops[0].id).toBe(top.shopId);
    });
  });

  describe('complaints', () => {
    it('hides a reported product: buyers lose it, the seller sees why and cannot show it again', async () => {
      const productId = await add(seller, { title: 'Часы «Rolex»' });
      const second = await registerBuyer(ctx, 'Merdan');
      await post(buyer, '/reports', { targetType: 'product', targetId: productId, reason: 'prohibited', note: 'Подделка' }).expect(204);
      await post(second, '/reports', { targetType: 'product', targetId: productId, reason: 'fraud' }).expect(204);

      const list = (await get(owner, '/admin/reports').expect(200)).body;
      const report = list.items.find((r: { targetId: string; reporter: { id: string } }) => r.targetId === productId && r.reporter.id === buyer.user.id);
      expect(report).toMatchObject({
        targetType: 'product',
        reason: 'prohibited',
        note: 'Подделка',
        status: 'open',
        sameTarget: 2,
        target: { exists: true, product: { id: productId, hidden: false }, shop: { id: seller.shopId }, user: { id: seller.user.id } },
        actions: ['dismiss', 'hide_product', 'block_shop', 'block_user'],
      });

      const done = (await post(owner, `/admin/reports/${report.id}/resolve`, { action: 'hide_product', note: 'Подделка бренда' }).expect(200)).body;
      expect(done).toMatchObject({ status: 'resolved', resolution: 'product_hidden', ownerNote: 'Подделка бренда', actions: [] });
      // One decision answers both complaints.
      const open = (await get(owner, '/admin/reports').expect(200)).body.items as Array<{ targetId: string }>;
      expect(open.filter((r) => r.targetId === productId)).toEqual([]);
      expect((await post(owner, `/admin/reports/${report.id}/resolve`, { action: 'dismiss' }).expect(409)).body.error).toBe('report_closed');

      expect(await inCatalog(productId)).toBe(false);
      expect((await get(seller, `/seller/products/${productId}`).expect(200)).body.moderation).toEqual({ reason: 'Подделка бренда' });
      expect((await patch(seller, `/seller/products/${productId}`, { visible: true }).expect(403)).body.error).toBe('product_moderated');
      // The seller can still fix the text (and the owner can show it again).
      await patch(seller, `/seller/products/${productId}`, { title: 'Часы' }).expect(200);

      const hidden = (await get(owner, '/admin/products/hidden').expect(200)).body.items;
      expect(hidden[0]).toMatchObject({ id: productId, reason: 'Подделка бренда', shop: { id: seller.shopId, name: 'Ak Ýol Trade' } });
      await post(owner, `/admin/products/${productId}/unhide`).expect(200);
      await post(owner, `/admin/products/${productId}/unhide`).expect(404);
      expect(await inCatalog(productId)).toBe(true);
      expect(await audit('product.hide', productId)).toHaveLength(1);
      expect(await audit('product.unhide', productId)).toHaveLength(1);
      expect(await audit('report.resolve', report.id)).toHaveLength(1);

      // Hiding directly, without a complaint.
      await post(owner, `/admin/products/${productId}/hide`, { reason: '' }).expect(400);
      await post(owner, `/admin/products/${productId}/hide`, { reason: 'Нет описания' }).expect(200);
      expect(await inCatalog(productId)).toBe(false);
      await post(owner, `/admin/products/${productId}/unhide`).expect(200);
    });

    it('shows the owner only the reported message and 20 around it, and writes that down', async () => {
      const merdan = await registerBuyer(ctx, 'Merdan');
      const chat = (await post(merdan, '/chats', { shopId: other.shopId }).expect(200)).body;
      for (let i = 1; i <= 30; i += 1) {
        await post(i % 2 ? merdan : other, `/chats/${chat.id}/messages`, { clientId: randomUUID(), text: `Сообщение ${i}` }).expect(201);
      }
      const all = (await get(merdan, `/chats/${chat.id}/messages?limit=50`).expect(200)).body.items as Array<{ id: string; seq: number }>;
      const rude = all.find((m) => m.seq === 15)!;
      await post(other, '/reports', { targetType: 'message', targetId: rude.id, reason: 'rude' }).expect(204);

      const report = ((await get(owner, '/admin/reports').expect(200)).body.items as Array<{ id: string; targetId: string }>).find((r) => r.targetId === rude.id)!;
      expect(report).toMatchObject({
        target: { conversationId: chat.id, user: { id: merdan.user.id }, buyer: { id: merdan.user.id, name: 'Merdan' }, shop: { id: other.shopId } },
        actions: ['dismiss', 'block_shop', 'block_user'],
      });
      // The list carries no message text.
      expect(JSON.stringify(report)).not.toContain('Сообщение');

      const detail = (await get(owner, `/admin/reports/${report.id}`).expect(200)).body;
      expect(detail.chat.focusSeq).toBe(15);
      expect(detail.chat.messages.map((m: { seq: number }) => m.seq)).toEqual(Array.from({ length: 21 }, (_, i) => i + 5));
      expect(detail.chat.messages[10]).toMatchObject({ seq: 15, side: 'buyer', text: 'Сообщение 15', fromMe: false, clientId: null });
      expect(await audit('report.view_chat', report.id)).toEqual([
        { actor_user_id: owner.user.id, meta: { conversationId: chat.id, messages: 21 } },
      ]);

      // A complaint about the whole conversation: the 21 messages before it, against the other side.
      await post(merdan, '/reports', { targetType: 'conversation', targetId: chat.id, reason: 'spam' }).expect(204);
      const whole = ((await get(owner, '/admin/reports').expect(200)).body.items as Array<{ id: string; targetId: string }>).find((r) => r.targetId === chat.id)!;
      const piece = (await get(owner, `/admin/reports/${whole.id}`).expect(200)).body;
      expect(piece.target.user.id).toBe(other.user.id);
      expect(piece.chat.focusSeq).toBeNull();
      expect(piece.chat.messages.map((m: { seq: number }) => m.seq)).toEqual(Array.from({ length: 21 }, (_, i) => i + 10));
      await post(owner, `/admin/reports/${whole.id}/resolve`, { action: 'dismiss' }).expect(200);

      // A decision that does not fit, then blocking the rude buyer.
      await post(owner, `/admin/reports/${report.id}/resolve`, { action: 'hide_product' }).expect(400);
      await post(owner, `/admin/reports/${report.id}/resolve`, { action: 'delete_everything' }).expect(400);
      expect((await post(owner, `/admin/reports/${report.id}/resolve`, { action: 'block_user' }).expect(200)).body.resolution).toBe('user_blocked');
      await get(merdan, '/me').expect(401);
    });

    it('does not let anyone else read complaints', async () => {
      const [first] = (await get(owner, '/admin/reports?status=closed').expect(200)).body.items as Array<{ id: string }>;
      await get(seller, `/admin/reports/${first.id}`).expect(403);
      await post(seller, `/admin/reports/${first.id}/resolve`, { action: 'dismiss' }).expect(403);
      await get(owner, `/admin/reports/${randomUUID()}`).expect(404);
    });
  });

  describe('categories', () => {
    it('lets the owner add, rename and hide categories; a used one is hidden, not deleted', async () => {
      const created = (await post(owner, '/admin/categories', { nameRu: 'Спорт', nameTk: 'Sport', icon: 'sports_soccer' }).expect(201)).body;
      expect(created).toMatchObject({ nameRu: 'Спорт', nameTk: 'Sport', icon: 'sports_soccer', isActive: true, productCount: 0 });
      expect(created.id).toMatch(/^c-[0-9a-f]{12}$/);
      const publicIds = async () => ((await api().get('/api/v1/categories').expect(200)).body.items as Array<{ id: string }>).map((c) => c.id);
      expect(await publicIds()).toContain(created.id);

      await post(owner, '/admin/categories', { nameRu: 'Космос', nameTk: 'Kosmos', icon: 'rocket' }).expect(400);
      await post(owner, '/admin/categories', { nameRu: '', nameTk: 'X' }).expect(400);
      await post(owner, '/admin/categories', { nameRu: 'a\u0000b', nameTk: 'X' }).expect(400);

      const ballId = await add(seller, { title: 'Мяч', categoryId: created.id });
      expect((await del(owner, `/admin/categories/${created.id}`).expect(409)).body.error).toBe('category_in_use');
      expect((await patch(owner, `/admin/categories/${created.id}`, { isActive: false, nameRu: 'Спорт и отдых' }).expect(200)).body).toMatchObject({
        nameRu: 'Спорт и отдых',
        isActive: false,
        productCount: 1,
      });
      expect(await publicIds()).not.toContain(created.id);
      // No new products go there; the old ones stay on sale.
      await post(seller, '/seller/products', { title: 'Ракетка', categoryId: created.id, price: 10, stock: 1 }).expect(400);
      expect(await inCatalog(ballId)).toBe(true);

      const typo = (await post(owner, '/admin/categories', { nameRu: 'Ошибка', nameTk: 'Ýalňyş' }).expect(201)).body;
      expect(typo.icon).toBe('category');
      await del(owner, `/admin/categories/${typo.id}`).expect(204);
      await del(owner, `/admin/categories/${typo.id}`).expect(404);
      await patch(owner, '/admin/categories/NOT_AN_ID', { sort: 1 }).expect(404);
      expect((await get(owner, '/admin/categories').expect(200)).body.icons).toContain('sports_soccer');
    });
  });

  describe('banners', () => {
    let picture: Buffer;
    const upload = (fields: Record<string, string>, file: Buffer | null = picture) => {
      let req = api().post('/api/v1/admin/banners').set('Authorization', bearer(owner));
      for (const [key, value] of Object.entries(fields)) req = req.field(key, value);
      return file ? req.attach('file', file, { filename: 'banner.png', contentType: 'image/png' }) : req;
    };
    const home = async () => (await api().get('/api/v1/catalog/home').expect(200)).body.banners as Array<{ id: string }>;
    const onDisk = (url: string) => join(ctx.config.media.dir, url.slice(ctx.config.media.urlPrefix.length + 1));

    beforeAll(async () => {
      picture = await sharp({ create: { width: 1600, height: 900, channels: 3, background: '#e11d48' } })
        .png()
        .toBuffer();
    });

    it('puts banners on the home screen in the owner\'s order, only where their link leads somewhere', async () => {
      await paidFor(seller.shopId, '30 days');
      const toShop = (await upload({ linkType: 'shop', linkId: seller.shopId, title: 'Скидки недели' }).expect(201)).body;
      expect(toShop).toMatchObject({
        width: 1200,
        height: 600,
        linkType: 'shop',
        linkId: seller.shopId,
        title: 'Скидки недели',
        isActive: true,
        linkWorks: true,
        shopName: 'Ak Ýol Trade',
      });
      const meta = await sharp(onDisk(toShop.imageUrl)).metadata();
      expect(meta).toMatchObject({ format: 'webp', width: 1200, height: 600 });
      expect(meta.exif).toBeUndefined();
      const toCategory = (await upload({ linkType: 'category', linkId: 'phones' }).expect(201)).body;
      const plain = (await upload({}).expect(201)).body;
      expect(plain).toMatchObject({ linkType: 'none', linkId: null, title: '' });

      await upload({ linkType: 'shop', linkId: randomUUID() }).expect(400);
      await upload({ linkType: 'category', linkId: 'no-such' }).expect(400);
      await upload({ linkType: 'shop' }).expect(400);
      await upload({ linkType: 'web', linkId: 'https://example.com' }).expect(400);
      await upload({}, null).expect(400);
      await upload({}, Buffer.from('not a picture')).expect(400);

      expect((await home()).map((b) => b.id)).toEqual([toShop.id, toCategory.id, plain.id]);
      expect((await home())[0]).toEqual({
        id: toShop.id,
        imageUrl: toShop.imageUrl,
        width: 1200,
        height: 600,
        linkType: 'shop',
        linkId: seller.shopId,
        title: 'Скидки недели',
      });

      // A blocked shop's banner leaves the home screen, and the owner sees why.
      await patch(owner, `/admin/shops/${seller.shopId}`, { status: 'blocked' }).expect(200);
      expect((await home()).map((b) => b.id)).toEqual([toCategory.id, plain.id]);
      const listed = (await get(owner, '/admin/banners').expect(200)).body.items as Array<{ id: string; linkWorks: boolean }>;
      expect(listed.find((b) => b.id === toShop.id)?.linkWorks).toBe(false);
      await patch(owner, `/admin/shops/${seller.shopId}`, { status: 'active' }).expect(200);

      await patch(owner, `/admin/banners/${plain.id}`, { sort: 0 }).expect(200);
      await patch(owner, `/admin/banners/${toCategory.id}`, { isActive: false }).expect(200);
      expect((await home()).map((b) => b.id)).toEqual([plain.id, toShop.id]);
      expect((await patch(owner, `/admin/banners/${toShop.id}`, { linkType: 'none' }).expect(200)).body).toMatchObject({ linkType: 'none', linkId: null });
      await patch(owner, `/admin/banners/${toShop.id}`, { linkType: 'category', linkId: 'nope' }).expect(400);

      await del(owner, `/admin/banners/${plain.id}`).expect(204);
      await expect(stat(onDisk(plain.imageUrl))).rejects.toThrow();
      await del(owner, `/admin/banners/${plain.id}`).expect(404);
      expect(await audit('banner.create')).toHaveLength(3);
      expect(await audit('banner.delete', plain.id)).toHaveLength(1);
    });
  });

  describe('figures', () => {
    it('counts users, shops by paying state, orders by day and subscription income', async () => {
      const productId = await add(seller, { title: 'Наушники', price: 150 });
      await post(buyer, '/orders', {
        customerName: 'Aýna',
        customerPhone: '+993 65 444555',
        address: 'Aşgabat',
        items: [{ productId, qty: 2 }],
      }).expect(201);

      const stats = (await get(owner, '/admin/stats').expect(200)).body;
      const scalar = async (query: string) => Number((await ctx.db.pool.query(query)).rows[0].n);
      expect(stats.users.total).toBe(await scalar('SELECT count(*) AS n FROM users'));
      expect(stats.users.blocked).toBe(1);
      expect(stats.shops.total).toBe(await scalar('SELECT count(*) AS n FROM shops'));
      const { paid, ending, grace, expired, blocked, pending } = stats.shops;
      expect(paid + ending + grace + expired + blocked + pending).toBe(stats.shops.total);

      expect(stats.ordersByDay).toHaveLength(14);
      const today = new Date(Date.now() + 5 * HOUR).toISOString().slice(0, 10);
      expect(stats.ordersByDay[13]).toEqual({ day: today, orders: 1, amount: 300 });
      expect(stats.orders).toMatchObject({ today: 1, week: 1 });

      expect(stats.revenueByMonth).toHaveLength(6);
      const income = (await scalar('SELECT coalesce(sum(amount_tenge), 0) AS n FROM subscription_payments WHERE cancelled_at IS NULL')) / 100;
      expect(stats.revenue.total).toBe(income);
      expect(stats.revenueByMonth.reduce((sum: number, m: { amount: number }) => sum + m.amount, 0)).toBe(income);
      expect(stats.reports.open).toBe(await scalar("SELECT count(*) AS n FROM reports WHERE status = 'open'"));
    });
  });

  describe('payment reminders', () => {
    it('reminds by push five days before the end, each day of the grace days, and once after hiding', async () => {
      const shop = await makeSeller(ctx, owner, 'Ýatlatma');
      await api().put('/api/v1/devices/current').set('Authorization', bearer(shop)).send({ platform: 'android', pushToken: 'seller-phone' }).expect(200);
      const reminders = ctx.app.get(RemindersService);
      // Noon in Ashgabat today, and the paid period ends three days later.
      const noon = new Date();
      noon.setUTCHours(7, 0, 0, 0);
      const at = (days: number, hours = 0) => new Date(noon.getTime() + days * DAY + hours * HOUR);
      const endsAt = async (date: Date) => ctx.db.pool.query('UPDATE shops SET subscription_until = $2, reminded_at = NULL WHERE id = $1', [shop.shopId, date]);
      const last = () => sender.to('seller-phone').at(-1);
      await endsAt(at(3));

      expect(await reminders.run(at(0, 11))).toBe(0); // 23:00 in Ashgabat: no pushes at night
      expect(await reminders.run(at(0))).toBe(1);
      expect(last()).toMatchObject({ title: 'Подписка закончится через 3 дня', body: 'Оплатите, чтобы магазин оставался в каталоге', data: { type: 'seller' } });
      expect(await reminders.run(at(0, 3))).toBe(0); // once a day
      expect(await reminders.run(at(1))).toBe(1);
      expect(last()?.title).toBe('Подписка закончится через 2 дня');

      expect(await reminders.run(at(4))).toBe(1);
      expect(last()).toMatchObject({ title: 'Подписка закончилась', body: 'Через 2 дня магазин скроется из каталога — оплатите подписку' });

      expect(await reminders.run(at(7))).toBe(1);
      expect(last()?.title).toBe('Магазин скрыт из каталога');
      expect(await reminders.run(at(8))).toBe(0);
      expect(await reminders.run(at(9))).toBe(0);

      // In Turkmen for a seller who chose it; nothing for a paid shop.
      await ctx.db.pool.query("UPDATE users SET locale = 'tk' WHERE id = $1", [shop.user.id]);
      await endsAt(at(5));
      expect(await reminders.run(at(0))).toBe(1);
      expect(last()).toMatchObject({ title: 'Abuna 5 günden gutarýar', body: 'Dükan katalogda galar ýaly abunany töläň' });
      await endsAt(at(20));
      expect(await reminders.run(at(0))).toBe(0);
    });

    it('tells the background check of a seller (phones without Google) about paying', async () => {
      const shop = await makeSeller(ctx, owner, 'Google ýok');
      const key = (await api().put('/api/v1/devices/current').set('Authorization', bearer(shop)).send({ platform: 'android' }).expect(200)).body.pollToken;
      const poll = async () => (await api().get('/api/v1/devices/poll').set('Authorization', `Device ${key}`).expect(200)).body;
      expect((await poll()).subscription).toBeNull();
      await paidFor(shop.shopId, '2 days');
      expect((await poll()).subscription).toMatchObject({ state: 'ending', daysLeft: 2 });
      await paidFor(shop.shopId, '-1 day');
      expect((await poll()).subscription).toMatchObject({ state: 'grace', daysLeft: 2 });
    });
  });
});
