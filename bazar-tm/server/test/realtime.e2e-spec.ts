import { randomUUID } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import { WebSocket } from 'ws';
import { RealtimeService } from '../src/realtime/realtime.service';
import { bearer, createTestApp, makeSeller, registerBuyer, signInOwner, Signed, TestContext } from './helpers';

type Event = Record<string, unknown> & { t: string };

/** A test client: keeps every event and waits for the one a test expects. */
class Client {
  readonly events: Event[] = [];
  readonly closed: Promise<{ code: number; reason: string }>;
  private readonly taken = new Set<Event>();
  private readonly waiting: Array<{ match: (e: Event) => boolean; done: (e: Event) => void }> = [];

  private constructor(readonly ws: WebSocket) {
    ws.on('message', (data) => {
      const event = JSON.parse(String(data)) as Event;
      this.events.push(event);
      const i = this.waiting.findIndex((w) => w.match(event));
      if (i >= 0) {
        this.taken.add(event);
        this.waiting.splice(i, 1)[0].done(event);
      }
    });
    this.closed = new Promise((resolve) => ws.on('close', (code, reason) => resolve({ code, reason: reason.toString() })));
  }

  static open(url: string): Promise<Client> {
    const ws = new WebSocket(url);
    return new Promise((resolve, reject) => {
      ws.once('open', () => resolve(new Client(ws)));
      ws.once('error', reject);
    });
  }

  send(frame: unknown): void {
    this.ws.send(typeof frame === 'string' ? frame : JSON.stringify(frame));
  }

  next(match: (e: Event) => boolean, ms = 3000): Promise<Event> {
    const ready = this.events.find((e) => !this.taken.has(e) && match(e));
    if (ready) {
      this.taken.add(ready);
      return Promise.resolve(ready);
    }
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(`no event within ${ms} ms; got ${JSON.stringify(this.events)}`)), ms);
      this.waiting.push({ match, done: (e) => (clearTimeout(timer), resolve(e)) });
    });
  }

  /** True when nothing matching arrived within [ms]. */
  async quiet(match: (e: Event) => boolean, ms = 300): Promise<boolean> {
    await new Promise((r) => setTimeout(r, ms));
    return !this.events.some((e) => !this.taken.has(e) && match(e));
  }

  close(): void {
    this.ws.close();
  }
}

/** Real time over WebSocket: sign-in by the first frame, events only to the two sides, limits, session end. */
describe('Realtime (e2e)', () => {
  let ctx: TestContext;
  let url: string;
  let owner: Signed;
  let shop: Signed & { shopId: string };
  let buyer: Signed;
  let stranger: Signed;
  let chatId: string;
  const clients: Client[] = [];

  const connect = async (who?: Signed): Promise<Client> => {
    const c = await Client.open(url);
    clients.push(c);
    if (who) {
      c.send({ t: 'auth', token: who.tokens.accessToken });
      await c.next((e) => e.t === 'ready');
    }
    return c;
  };
  const send = (who: Signed, text: string, clientId = randomUUID()) =>
    ctx.api().post(`/api/v1/chats/${chatId}/messages`).set('Authorization', bearer(who)).send({ clientId, text }).expect(201);

  beforeAll(async () => {
    ctx = await createTestApp();
    await ctx.app.listen(0, '127.0.0.1');
    url = `ws://127.0.0.1:${(ctx.app.getHttpServer().address() as AddressInfo).port}/api/v1/ws`;
    owner = await signInOwner(ctx);
    shop = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    buyer = await registerBuyer(ctx, 'Aýna');
    stranger = await registerBuyer(ctx, 'Stranger');
    chatId = (await ctx.api().post('/api/v1/chats').set('Authorization', bearer(buyer)).send({ shopId: shop.shopId }).expect(200)).body.id;
  });

  afterEach(() => {
    for (const c of clients.splice(0)) c.close();
  });

  afterAll(async () => {
    await ctx.close();
  });

  it('answers only on its own address', async () => {
    const status = await new Promise<number>((resolve) => {
      const ws = new WebSocket(url.replace('/ws', '/nope'));
      ws.on('unexpected-response', (_req, res) => resolve(res.statusCode ?? 0));
      ws.on('error', () => undefined);
    });
    expect(status).toBe(404);
  });

  it('closes a connection that does not sign in with a valid token', async () => {
    const forged = await connect();
    forged.send({ t: 'auth', token: 'not-a-token' });
    expect((await forged.closed).code).toBe(4401);
    const chatty = await connect();
    chatty.send({ t: 'typing', conversationId: chatId });
    expect((await chatty.closed).code).toBe(4401);
    const garbage = await connect();
    garbage.send('{oops');
    expect((await garbage.closed).code).toBe(4400);
  });

  it('brings a new message to both sides at once, each with its own point of view', async () => {
    const buyerApp = await connect(buyer);
    const shopApp = await connect(shop);
    const strangerApp = await connect(stranger);
    const clientId = randomUUID();
    const sent = (await send(buyer, 'Есть синий?', clientId)).body;

    const atShop = await shopApp.next((e) => e.t === 'message');
    expect(atShop).toMatchObject({ conversationId: chatId, message: { id: sent.id, text: 'Есть синий?', fromMe: false, clientId: null } });
    const atBuyer = await buyerApp.next((e) => e.t === 'message');
    expect(atBuyer).toMatchObject({ message: { id: sent.id, fromMe: true, clientId } });
    expect(await strangerApp.quiet((e) => e.t === 'message')).toBe(true);
  });

  it('passes "typing" to the other side only', async () => {
    const buyerApp = await connect(buyer);
    const shopApp = await connect(shop);
    const strangerApp = await connect(stranger);
    buyerApp.send({ t: 'typing', conversationId: chatId });
    expect(await shopApp.next((e) => e.t === 'typing')).toEqual({ t: 'typing', conversationId: chatId });
    // Somebody else can't make the shop see "typing", and a non-id is ignored without harm.
    strangerApp.send({ t: 'typing', conversationId: chatId });
    strangerApp.send({ t: 'typing', conversationId: 'x' });
    expect(await shopApp.quiet((e) => e.t === 'typing', 400)).toBe(true);
    expect(await buyerApp.quiet((e) => e.t === 'typing')).toBe(true);
  });

  it('turns acks and reading into ticks on the sender side', async () => {
    const buyerApp = await connect(buyer);
    const shopApp = await connect(shop);
    const shopSecondPhone = await connect(shop);
    const msg = (await send(buyer, 'Когда доставка?')).body;
    await shopApp.next((e) => e.t === 'message');

    shopApp.send({ t: 'delivered', conversationId: chatId, seq: msg.seq });
    expect(await buyerApp.next((e) => e.t === 'receipt')).toMatchObject({ conversationId: chatId, deliveredSeq: msg.seq });

    await ctx.api().post(`/api/v1/chats/${chatId}/read`).set('Authorization', bearer(shop)).send({ seq: msg.seq }).expect(200);
    expect(await buyerApp.next((e) => e.t === 'receipt' && e.readSeq === msg.seq)).toMatchObject({ deliveredSeq: msg.seq });
    // The shop's other phone clears its unread counter.
    expect(await shopSecondPhone.next((e) => e.t === 'read')).toEqual({ t: 'read', conversationId: chatId, seq: msg.seq });
  });

  it('tells the shop about a new order and the buyer about its status at once', async () => {
    const buyerApp = await connect(buyer);
    const shopApp = await connect(shop);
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
    expect(await shopApp.next((e) => e.t === 'orders')).toEqual({ t: 'orders', waiting: 1 });
    expect(await shopApp.next((e) => e.t === 'order')).toMatchObject({ id: order.id, number: order.number, status: 'new' });

    await ctx.api().patch(`/api/v1/seller/orders/${order.id}`).set('Authorization', bearer(shop)).send({ status: 'confirmed' }).expect(200);
    expect(await buyerApp.next((e) => e.t === 'order' && e.status === 'confirmed')).toMatchObject({ id: order.id });
    expect(await shopApp.next((e) => e.t === 'orders' && e.waiting === 0)).toBeTruthy();
  });

  it('closes the sockets of a session that ended', async () => {
    const person = await registerBuyer(ctx, 'Leaving');
    const app = await connect(person);
    await ctx.api().post('/api/v1/auth/logout-all').set('Authorization', bearer(person)).expect(204);
    await ctx.app.get(RealtimeService).checkSessions();
    expect((await app.closed).code).toBe(4401);
  });

  it('cuts off a flood of frames and keeps a few connections per account', async () => {
    const flood = await connect(buyer);
    for (let i = 0; i < 45; i += 1) flood.send({ t: 'ping' });
    expect((await flood.closed).code).toBe(4429);

    const phones = [];
    for (let i = 0; i < 6; i += 1) phones.push(await connect(stranger));
    expect((await phones[0].closed).code).toBe(4409);
  });
});
