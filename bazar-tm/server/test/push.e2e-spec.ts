import { randomUUID } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import { WebSocket } from 'ws';
import { DevicesService } from '../src/push/devices';
import { PushMessage, PushSender, PushService, SendResult } from '../src/push/push.service';
import { bearer, createTestApp, makeSeller, registerBuyer, signInOwner, Signed, TestContext } from './helpers';

/** Catches notifications instead of sending them to Google. */
class FakeSender implements PushSender {
  readonly enabled = true;
  readonly sent: Array<{ token: string; message: PushMessage }> = [];
  readonly results = new Map<string, SendResult>();

  async send(token: string, message: PushMessage): Promise<SendResult> {
    this.sent.push({ token, message });
    return this.results.get(token) ?? 'ok';
  }

  to(token: string) {
    return this.sent.filter((s) => s.token === token).map((s) => s.message);
  }
}

async function until(check: () => boolean | Promise<boolean>, ms = 3000): Promise<void> {
  const end = Date.now() + ms;
  while (!(await check())) {
    if (Date.now() > end) throw new Error('condition not met in time');
    await new Promise((r) => setTimeout(r, 20));
  }
}
const pause = (ms: number) => new Promise((r) => setTimeout(r, ms));

/**
 * Push notifications and the background check: only for phones where the app is closed, never
 * with the message text, in the person's language, and nothing after signing out.
 */
describe('Push and devices (e2e)', () => {
  let ctx: TestContext;
  let sender: FakeSender;
  let shop: Signed & { shopId: string };
  let buyer: Signed;
  let chatId: string;

  const register = (who: Signed, pushToken?: string) =>
    ctx
      .api()
      .put('/api/v1/devices/current')
      .set('Authorization', bearer(who))
      .send({ platform: 'android', ...(pushToken && { pushToken }) });
  const poll = (token: string) => ctx.api().get('/api/v1/devices/poll').set('Authorization', `Device ${token}`);
  const send = (who: Signed, text: string) =>
    ctx.api().post(`/api/v1/chats/${chatId}/messages`).set('Authorization', bearer(who)).send({ clientId: randomUUID(), text }).expect(201);

  beforeAll(async () => {
    sender = new FakeSender();
    ctx = await createTestApp({}, { pushSender: sender });
    await ctx.app.listen(0, '127.0.0.1');
    const owner = await signInOwner(ctx);
    shop = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    buyer = await registerBuyer(ctx, 'Aýna');
    chatId = (await ctx.api().post('/api/v1/chats').set('Authorization', bearer(buyer)).send({ shopId: shop.shopId }).expect(200)).body.id;
    await register(shop, 'shop-phone').expect(200);
    await register(buyer, 'buyer-phone').expect(200);
  });

  afterAll(async () => {
    await ctx.close();
  });

  it('gives the app its public Firebase settings, or null while push is not set up', async () => {
    const res = await ctx.api().get('/api/v1/config/push').expect(200);
    expect(res.body).toEqual({ firebase: null });
    expect(res.headers['cache-control']).toBe('public, max-age=3600');
    const firebase = {
      FIREBASE_API_KEY: 'A'.repeat(39),
      FIREBASE_APP_ID: '1:123456789012:android:0a1b2c3d4e5f',
      FIREBASE_SENDER_ID: '123456789012',
      FIREBASE_PROJECT_ID: 'bazar-tm-1a2b3',
    };
    const configured = await createTestApp(firebase, { pushSender: new FakeSender() });
    try {
      expect((await configured.api().get('/api/v1/config/push').expect(200)).body.firebase).toMatchObject({ projectId: 'bazar-tm-1a2b3' });
    } finally {
      await configured.close();
    }
    // Settings without a working key: phones must keep their own background check.
    const keyless = await createTestApp(firebase);
    try {
      expect((await keyless.api().get('/api/v1/config/push').expect(200)).body).toEqual({ firebase: null });
    } finally {
      await keyless.close();
    }
  });

  it('tells a shop about a new message without its text or the buyer name', async () => {
    await send(buyer, 'Мой адрес: Aşgabat, 12-nji köçe, telefon 65 444555');
    await until(() => sender.to('shop-phone').length === 1);
    const [push] = sender.to('shop-phone');
    expect(push).toEqual({
      title: 'Новое сообщение',
      body: 'Покупатель ждёт ответа',
      data: { type: 'chat', conversationId: chatId },
      collapseKey: `chat-${chatId}`,
    });
    expect(JSON.stringify(sender.sent)).not.toMatch(/Aşgabat|444555|Aýna/);
  });

  it('makes one notification of several messages in a row', async () => {
    const before = sender.to('buyer-phone').length;
    await ctx.api().patch('/api/v1/me').set('Authorization', bearer(buyer)).send({ locale: 'tk' }).expect(200);
    await send(shop, 'Да, есть');
    await send(shop, 'Синий и чёрный');
    await send(shop, 'Цена та же');
    await until(() => sender.to('buyer-phone').length > before);
    await pause(200);
    const pushes = sender.to('buyer-phone').slice(before);
    // In the buyer's language, with the shop's public name.
    expect(pushes).toEqual([{ title: 'Ak Ýol Trade', body: 'Täze hat', data: { type: 'chat', conversationId: chatId }, collapseKey: `chat-${chatId}` }]);
  });

  it('sends nothing while the app is open: the WebSocket brings the message', async () => {
    const port = (ctx.app.getHttpServer().address() as AddressInfo).port;
    const ws = new WebSocket(`ws://127.0.0.1:${port}/api/v1/ws`);
    await new Promise((r) => ws.once('open', r));
    ws.send(JSON.stringify({ t: 'auth', token: shop.tokens.accessToken }));
    await new Promise((r) => ws.once('message', r));
    const before = sender.to('shop-phone').length;
    ctx.app.get(PushService).resetThrottle();
    await send(buyer, 'Вы здесь?');
    await pause(300);
    expect(sender.to('shop-phone').length).toBe(before);
    ws.close();
  });

  it('tells the shop about a new order and the buyer about its status', async () => {
    const product = (
      await ctx
        .api()
        .post('/api/v1/seller/products')
        .set('Authorization', bearer(shop))
        .send({ title: 'Чехол', categoryId: 'phones', price: 99.5, stock: 5 })
        .expect(201)
    ).body.id;
    const order = (
      await ctx
        .api()
        .post('/api/v1/orders')
        .set('Authorization', bearer(buyer))
        .send({ customerName: 'Aýna', customerPhone: '+993 65 444555', address: 'Aşgabat', items: [{ productId: product, qty: 1 }] })
        .expect(201)
    ).body;
    await until(() => sender.to('shop-phone').some((m) => m.data.type === 'order'));
    expect(sender.to('shop-phone').find((m) => m.data.type === 'order')).toEqual({
      title: `Новый заказ № ${order.number}`,
      body: 'Подтвердите его в панели торговца',
      data: { type: 'order', orderId: order.id, as: 'shop' },
      collapseKey: `order-${order.id}`,
    });
    await ctx.api().patch(`/api/v1/seller/orders/${order.id}`).set('Authorization', bearer(shop)).send({ status: 'confirmed' }).expect(200);
    await until(() => sender.to('buyer-phone').some((m) => m.data.orderId === order.id));
    expect(sender.to('buyer-phone').find((m) => m.data.orderId === order.id)).toMatchObject({
      title: `Sargyt № ${order.number}`,
      body: 'Dükan sargydy tassyklady',
      data: { type: 'order', orderId: order.id, as: 'buyer' },
    });
  });

  it('answers the background check with counts only, for a live key', async () => {
    const shopKey = (await register(shop, 'shop-phone').expect(200)).body.pollToken as string;
    const counts = (await poll(shopKey).expect(200)).body;
    expect(counts).toEqual({ chats: 1, orders: 0, subscription: null, announcements: 0 });
    // A wrong or missing key, a key of another format.
    await poll(`${shopKey.split('.')[0]}.${'A'.repeat(43)}`).expect(401);
    await ctx.api().get('/api/v1/devices/poll').expect(401);
    await poll('nonsense').expect(401);
    // Registering again gives a new key; the old one stops working.
    const fresh = (await register(shop, 'shop-phone').expect(200)).body.pollToken as string;
    await poll(shopKey).expect(401);
    await poll(fresh).expect(200);
  });

  it('stops pushes and the background check after signing out', async () => {
    const person = await registerBuyer(ctx, 'Leaving');
    const key = (await register(person, 'leaving-phone').expect(200)).body.pollToken as string;
    await poll(key).expect(200);
    await ctx.api().post('/api/v1/auth/logout').send({ refreshToken: person.tokens.refreshToken }).expect(204);
    await poll(key).expect(401);
    expect(await ctx.app.get(DevicesService).cleanup()).toBeGreaterThanOrEqual(1);
    expect((await ctx.db.pool.query('SELECT 1 FROM devices WHERE push_token = $1', ['leaving-phone'])).rowCount).toBe(0);
  });

  it('moves a push token to the account now signed in on the phone, and forgets dead tokens', async () => {
    const other = await registerBuyer(ctx, 'Second account');
    await register(other, 'buyer-phone').expect(200);
    const rows = await ctx.db.pool.query('SELECT user_id FROM devices WHERE push_token = $1', ['buyer-phone']);
    expect(rows.rows).toEqual([{ user_id: other.user.id }]);

    await register(shop, 'dead-token').expect(200);
    sender.results.set('dead-token', 'invalid_token');
    ctx.app.get(PushService).resetThrottle();
    await send(buyer, 'Ещё вопрос');
    await until(() => sender.to('dead-token').length === 1);
    await until(async () => (await ctx.db.pool.query('SELECT 1 FROM devices WHERE push_token = $1', ['dead-token'])).rowCount === 0);
  });
});
