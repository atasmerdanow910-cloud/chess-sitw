import { randomUUID } from 'node:crypto';
import { bearer, createTestApp, makeSeller, registerBuyer, signInOwner, Signed, TestContext } from './helpers';

type Seller = Signed & { shopId: string };

/**
 * Chat: only the two sides see a conversation, a shop writes first only to its buyers,
 * a repeated message is one message, read/delivered marks, blocking, complaints.
 */
describe('Chat (e2e)', () => {
  let ctx: TestContext;
  let owner: Signed;
  let shopA: Seller;
  let shopB: Seller;
  let aina: Signed;
  let merdan: Signed;

  const api = () => ctx.api();
  const open = (who: Signed, shopId: string) => api().post('/api/v1/chats').set('Authorization', bearer(who)).send({ shopId });
  const send = (who: Signed, id: string, body: Record<string, unknown>) =>
    api()
      .post(`/api/v1/chats/${id}/messages`)
      .set('Authorization', bearer(who))
      .send({ clientId: randomUUID(), ...body });
  const list = async (who: Signed) => (await api().get('/api/v1/chats').set('Authorization', bearer(who)).expect(200)).body;
  const product = async (seller: Signed, title = 'Чехол'): Promise<string> =>
    (
      await api()
        .post('/api/v1/seller/products')
        .set('Authorization', bearer(seller))
        .send({ title, categoryId: 'phones', price: 99.5, stock: 10 })
        .expect(201)
    ).body.id;
  const order = async (buyer: Signed, productId: string): Promise<{ id: string; number: number }> =>
    (
      await api()
        .post('/api/v1/orders')
        .set('Authorization', bearer(buyer))
        .send({ customerName: 'Aýna', customerPhone: '+993 65 444555', address: 'Aşgabat', items: [{ productId, qty: 1 }] })
        .expect(201)
    ).body;

  beforeAll(async () => {
    ctx = await createTestApp();
    owner = await signInOwner(ctx);
    shopA = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    shopB = await makeSeller(ctx, owner, 'Merjen Moda');
    aina = await registerBuyer(ctx, 'Aýna');
    merdan = await registerBuyer(ctx, 'Merdan');
  });

  afterAll(async () => {
    await ctx.close();
  });

  it('needs an account', async () => {
    await api().get('/api/v1/chats').expect(401);
    await api().post('/api/v1/chats').send({ shopId: shopA.shopId }).expect(401);
  });

  it('opens one conversation per buyer and shop; an empty one is not listed', async () => {
    const first = (await open(aina, shopA.shopId).expect(200)).body;
    const again = (await open(aina, shopA.shopId).expect(200)).body;
    expect(again.id).toBe(first.id);
    expect(first).toMatchObject({ side: 'buyer', peer: { name: 'Ak Ýol Trade', shopId: shopA.shopId }, last: null, unread: 0 });
    expect((await list(aina)).items).toEqual([]);
  });

  it('does not open a chat with your own shop, an unknown or hidden shop', async () => {
    expect((await open(shopA, shopA.shopId).expect(400)).body.error).toBe('own_shop');
    await open(aina, randomUUID()).expect(404);
    // Past the paid period and the grace days: hidden.
    await ctx.db.pool.query("UPDATE shops SET subscription_until = now() - interval '10 days' WHERE id = $1", [shopB.shopId]);
    await open(merdan, shopB.shopId).expect(404);
    await ctx.db.pool.query("UPDATE shops SET subscription_until = now() + interval '30 days' WHERE id = $1", [shopB.shopId]);
  });

  it('delivers a message to the other side with the right names and counters', async () => {
    const chat = (await open(aina, shopA.shopId).expect(200)).body;
    const sent = (await send(aina, chat.id, { text: '  Здравствуйте! Есть синий?  ' }).expect(201)).body;
    expect(sent).toMatchObject({ seq: 1, side: 'buyer', fromMe: true, kind: 'text', text: 'Здравствуйте! Есть синий?', media: null });

    const mine = (await list(aina)).items;
    expect(mine).toHaveLength(1);
    expect(mine[0]).toMatchObject({ id: chat.id, unread: 0, last: { seq: 1, fromMe: true, text: 'Здравствуйте! Есть синий?' } });

    const shopList = (await list(shopA)).items;
    expect(shopList[0]).toMatchObject({ id: chat.id, side: 'shop', peer: { name: 'Aýna', logoUrl: null, shopId: null }, unread: 1, last: { fromMe: false } });
    // The shop never gets the buyer's phone from the chat.
    expect(JSON.stringify(shopList)).not.toContain(aina.phone.replace(/\D/g, '').slice(-6));
    expect((await api().get('/api/v1/chats/unread').set('Authorization', bearer(shopA)).expect(200)).body).toEqual({ conversations: 1 });
  });

  it('keeps one message when the app repeats it with the same clientId', async () => {
    const chat = (await open(aina, shopA.shopId).expect(200)).body;
    const clientId = randomUUID();
    const first = await api().post(`/api/v1/chats/${chat.id}/messages`).set('Authorization', bearer(aina)).send({ clientId, text: 'Один раз' }).expect(201);
    const repeat = await api().post(`/api/v1/chats/${chat.id}/messages`).set('Authorization', bearer(aina)).send({ clientId, text: 'Один раз' }).expect(200);
    expect(repeat.body.id).toBe(first.body.id);
    expect(repeat.body.clientId).toBe(clientId);
    const [a, b] = await Promise.all([
      api().post(`/api/v1/chats/${chat.id}/messages`).set('Authorization', bearer(aina)).send({ clientId: randomUUID(), text: 'x' }),
      api().post(`/api/v1/chats/${chat.id}/messages`).set('Authorization', bearer(aina)).send({ clientId: randomUUID(), text: 'y' }),
    ]);
    expect([a.status, b.status].sort()).toEqual([201, 201]);
    expect(new Set([a.body.seq, b.body.seq]).size).toBe(2);
    // The same clientId in another conversation is a mistake of the app, not a repeat.
    const other = (await open(aina, shopB.shopId).expect(200)).body;
    await api().post(`/api/v1/chats/${other.id}/messages`).set('Authorization', bearer(aina)).send({ clientId, text: 'x' }).expect(400);
  });

  it('hides conversations from everyone but the two sides', async () => {
    const chat = (await open(aina, shopA.shopId).expect(200)).body;
    for (const stranger of [merdan, shopB]) {
      await api().get(`/api/v1/chats/${chat.id}`).set('Authorization', bearer(stranger)).expect(404);
      await api().get(`/api/v1/chats/${chat.id}/messages`).set('Authorization', bearer(stranger)).expect(404);
      await send(stranger, chat.id, { text: 'Привет' }).expect(404);
      await api().post(`/api/v1/chats/${chat.id}/read`).set('Authorization', bearer(stranger)).send({ seq: 1 }).expect(404);
      await api().post(`/api/v1/chats/${chat.id}/block`).set('Authorization', bearer(stranger)).expect(404);
      await api().post(`/api/v1/chats/${chat.id}/media`).set('Authorization', bearer(stranger)).field('kind', 'photo').expect(404);
      expect((await list(stranger)).items.map((c: { id: string }) => c.id)).not.toContain(chat.id);
    }
    await api().get('/api/v1/chats/not-a-uuid').set('Authorization', bearer(aina)).expect(404);
  });

  it('lets a shop write first only to a buyer who ordered from it', async () => {
    await api().post('/api/v1/seller/chats').set('Authorization', bearer(aina)).send({ orderId: randomUUID() }).expect(403);
    const p = await product(shopB, 'Платье');
    const o = await order(merdan, p);
    // Not this shop's order.
    await api().post('/api/v1/seller/chats').set('Authorization', bearer(shopA)).send({ orderId: o.id }).expect(404);
    const chat = (await api().post('/api/v1/seller/chats').set('Authorization', bearer(shopB)).send({ orderId: o.id }).expect(200)).body;
    expect(chat).toMatchObject({ side: 'shop', peer: { name: 'Merdan' } });
    const msg = (await send(shopB, chat.id, { text: 'Уточните адрес, пожалуйста', orderId: o.id }).expect(201)).body;
    expect(msg.order).toMatchObject({ id: o.id, number: o.number, status: 'new', total: 99.5 });
    const buyerSide = (await list(merdan)).items.find((c: { id: string }) => c.id === chat.id);
    expect(buyerSide).toMatchObject({ side: 'buyer', peer: { name: 'Merjen Moda' }, unread: 1, last: { card: 'order', fromMe: false } });
  });

  it('keeps cards to the conversation: a product of this shop, an order of this buyer', async () => {
    const chat = (await open(aina, shopA.shopId).expect(200)).body;
    const ownProduct = await product(shopA, 'Redmi Note 14');
    const foreignProduct = await product(shopB, 'Сумка');
    await send(aina, chat.id, { text: 'Про этот', productId: foreignProduct }).expect(404);
    const card = (await send(aina, chat.id, { productId: ownProduct }).expect(201)).body;
    expect(card).toMatchObject({ kind: 'text', text: '', product: { id: ownProduct, title: 'Redmi Note 14', price: 99.5, available: true } });
    const foreignOrder = await order(merdan, ownProduct);
    await send(aina, chat.id, { text: 'Мой заказ', orderId: foreignOrder.id }).expect(404);
  });

  it('checks the message itself', async () => {
    const chat = (await open(aina, shopA.shopId).expect(200)).body;
    expect((await send(aina, chat.id, { text: '   ' }).expect(400)).body.fields).toEqual(['text']);
    await send(aina, chat.id, { text: 'x'.repeat(2001) }).expect(400);
    await send(aina, chat.id, { text: 'bad\u0007bell' }).expect(400);
    await send(aina, chat.id, { text: 'Две\nстроки' }).expect(201);
    await send(aina, chat.id, { text: 'x', clientId: 'nope' }).expect(400);
    await send(aina, chat.id, { text: 'x', side: 'shop' }).expect(400);
    await send(aina, chat.id, { mediaId: randomUUID() }).expect(400);
  });

  it('moves the delivered and read marks, and the unread counters with them', async () => {
    const chat = (await open(merdan, shopA.shopId).expect(200)).body;
    const one = (await send(merdan, chat.id, { text: 'Первое' }).expect(201)).body;
    const two = (await send(merdan, chat.id, { text: 'Второе' }).expect(201)).body;
    const before = (await api().get(`/api/v1/chats/${chat.id}`).set('Authorization', bearer(merdan)).expect(200)).body;
    expect(before).toMatchObject({ peerDeliveredSeq: 0, peerReadSeq: 0 });

    // The shop's phone loads the list: delivered. Opens the conversation: still only delivered.
    await list(shopA);
    const page = (await api().get(`/api/v1/chats/${chat.id}/messages`).set('Authorization', bearer(shopA)).expect(200)).body;
    expect(page.items.map((m: { text: string }) => m.text)).toEqual(['Первое', 'Второе']);
    expect(page.items[0]).toMatchObject({ fromMe: false, clientId: null });
    let seen = (await api().get(`/api/v1/chats/${chat.id}`).set('Authorization', bearer(merdan)).expect(200)).body;
    expect(seen).toMatchObject({ peerDeliveredSeq: two.seq, peerReadSeq: 0 });

    // Reads the first one only, then everything (a too big number is cut to the last message).
    await api().post(`/api/v1/chats/${chat.id}/read`).set('Authorization', bearer(shopA)).send({ seq: one.seq }).expect(200);
    expect((await api().get(`/api/v1/chats/${chat.id}`).set('Authorization', bearer(shopA)).expect(200)).body.unread).toBe(1);
    const read = await api().post(`/api/v1/chats/${chat.id}/read`).set('Authorization', bearer(shopA)).send({ seq: 999 }).expect(200);
    expect(read.body).toEqual({ readSeq: two.seq });
    seen = (await api().get(`/api/v1/chats/${chat.id}`).set('Authorization', bearer(merdan)).expect(200)).body;
    expect(seen).toMatchObject({ peerDeliveredSeq: two.seq, peerReadSeq: two.seq });
    expect((await api().get(`/api/v1/chats/${chat.id}`).set('Authorization', bearer(shopA)).expect(200)).body.unread).toBe(0);

    // A mark never moves back.
    await api().post(`/api/v1/chats/${chat.id}/read`).set('Authorization', bearer(shopA)).send({ seq: 0 }).expect(200);
    expect((await api().get(`/api/v1/chats/${chat.id}`).set('Authorization', bearer(merdan)).expect(200)).body.peerReadSeq).toBe(two.seq);
  });

  it('pages through the history: newest first, older on demand, newer after a reconnect', async () => {
    const buyer = await registerBuyer(ctx, 'Gülşat');
    const chat = (await open(buyer, shopA.shopId).expect(200)).body;
    for (let i = 1; i <= 12; i += 1) await send(buyer, chat.id, { text: `m${i}` }).expect(201);
    const latest = (await api().get(`/api/v1/chats/${chat.id}/messages?limit=5`).set('Authorization', bearer(buyer)).expect(200)).body;
    expect(latest.items.map((m: { text: string }) => m.text)).toEqual(['m8', 'm9', 'm10', 'm11', 'm12']);
    expect(latest).toMatchObject({ hasMore: true, lastSeq: 12 });
    const older = (await api().get(`/api/v1/chats/${chat.id}/messages?limit=5&before=8`).set('Authorization', bearer(buyer)).expect(200)).body;
    expect(older.items.map((m: { seq: number }) => m.seq)).toEqual([3, 4, 5, 6, 7]);
    const oldest = (await api().get(`/api/v1/chats/${chat.id}/messages?limit=5&before=3`).set('Authorization', bearer(buyer)).expect(200)).body;
    expect(oldest).toMatchObject({ hasMore: false });
    expect(oldest.items).toHaveLength(2);
    const newer = (await api().get(`/api/v1/chats/${chat.id}/messages?after=10`).set('Authorization', bearer(buyer)).expect(200)).body;
    expect(newer.items.map((m: { seq: number }) => m.seq)).toEqual([11, 12]);
    await api().get(`/api/v1/chats/${chat.id}/messages?limit=500`).set('Authorization', bearer(buyer)).expect(400);
  });

  it('blocks: while one side has blocked, nobody writes; unblocking opens it again', async () => {
    const buyer = await registerBuyer(ctx, 'Jeren');
    const chat = (await open(buyer, shopA.shopId).expect(200)).body;
    await send(buyer, chat.id, { text: 'Спам' }).expect(201);
    const blocked = (await api().post(`/api/v1/chats/${chat.id}/block`).set('Authorization', bearer(shopA)).expect(200)).body;
    expect(blocked).toMatchObject({ blockedByMe: true, blockedByPeer: false });
    expect((await send(buyer, chat.id, { text: 'Ещё' }).expect(403)).body.error).toBe('chat_blocked');
    expect((await send(shopA, chat.id, { text: 'Ответ' }).expect(403)).body.error).toBe('chat_blocked');
    expect((await api().get(`/api/v1/chats/${chat.id}`).set('Authorization', bearer(buyer)).expect(200)).body).toMatchObject({ blockedByPeer: true });
    // Only the side that blocked can unblock its own block.
    await api().delete(`/api/v1/chats/${chat.id}/block`).set('Authorization', bearer(buyer)).expect(200);
    await send(buyer, chat.id, { text: 'Ещё' }).expect(403);
    await api().delete(`/api/v1/chats/${chat.id}/block`).set('Authorization', bearer(shopA)).expect(200);
    await send(buyer, chat.id, { text: 'Ещё' }).expect(201);
  });

  it('stops a shop blocked by the platform from chatting', async () => {
    const shop = await makeSeller(ctx, owner, 'Blocked Shop');
    const buyer = await registerBuyer(ctx, 'Aman');
    const chat = (await open(buyer, shop.shopId).expect(200)).body;
    await ctx.db.pool.query("UPDATE shops SET status = 'blocked' WHERE id = $1", [shop.shopId]);
    expect((await send(buyer, chat.id, { text: 'Алло' }).expect(403)).body.error).toBe('shop_blocked');
    expect((await api().get(`/api/v1/chats/${chat.id}`).set('Authorization', bearer(buyer)).expect(200)).body.shopActive).toBe(false);
    await open(await registerBuyer(ctx, 'Other'), shop.shopId).expect(404);
  });

  it('takes complaints once per target, only about what the person can see', async () => {
    const chat = (await open(aina, shopA.shopId).expect(200)).body;
    const msg = (await send(shopA, chat.id, { text: 'Переведите предоплату на карту' }).expect(201)).body;
    const report = (who: Signed, body: Record<string, unknown>) => api().post('/api/v1/reports').set('Authorization', bearer(who)).send(body);
    await report(aina, { targetType: 'message', targetId: msg.id, reason: 'fraud', note: 'Просит деньги вперёд' }).expect(204);
    await report(aina, { targetType: 'message', targetId: msg.id, reason: 'fraud' }).expect(204);
    await report(aina, { targetType: 'conversation', targetId: chat.id, reason: 'spam' }).expect(204);
    await report(merdan, { targetType: 'message', targetId: msg.id, reason: 'fraud' }).expect(404);
    await report(merdan, { targetType: 'conversation', targetId: chat.id, reason: 'spam' }).expect(404);
    await report(merdan, { targetType: 'shop', targetId: shopA.shopId, reason: 'prohibited' }).expect(204);
    await report(merdan, { targetType: 'user', targetId: aina.user.id, reason: 'rude' }).expect(400);
    await report(merdan, { targetType: 'shop', targetId: shopA.shopId, reason: 'because' }).expect(400);
    const rows = await ctx.db.pool.query('SELECT target_type, reason, note FROM reports WHERE reporter_id = $1 ORDER BY created_at', [aina.user.id]);
    expect(rows.rows).toEqual([
      { target_type: 'message', reason: 'fraud', note: 'Просит деньги вперёд' },
      { target_type: 'conversation', reason: 'spam', note: '' },
    ]);
  });

  it('slows down a flood of messages', async () => {
    const buyer = await registerBuyer(ctx, 'Flood');
    const chat = (await open(buyer, shopA.shopId).expect(200)).body;
    for (let i = 0; i < 30; i += 1) await send(buyer, chat.id, { text: `${i}` }).expect(201);
    expect((await send(buyer, chat.id, { text: 'one more' }).expect(429)).body.error).toBe('too_many_requests');
  });
});
