import { HttpStatus, Inject, Injectable, OnModuleInit } from '@nestjs/common';
import { and, asc, count, desc, eq, gt, inArray, isNull, lt, ne, or, sql } from 'drizzle-orm';
import { alias } from 'drizzle-orm/pg-core';
import { isUUID } from 'class-validator';
import type { Request, Response } from 'express';
import { productVisible, shopVisible } from '../catalog/catalog.service';
import { ApiError, errors } from '../common/api-error';
import { AuthUser } from '../common/auth-user';
import { DB, Db } from '../db/db.module';
import {
  ChatSide,
  chatMedia,
  ChatMediaRow,
  ConversationRow,
  conversations,
  MessageKind,
  MessageRow,
  messages,
  orders,
  OrderStatus,
  productMedia,
  products,
  reports,
  reviews,
  shops,
  users,
} from '../db/schema';
import { MediaService } from '../media/media.service';
import { ProductsService } from '../products/products.service';
import { pushTexts, PushService } from '../push/push.service';
import { RealtimeService } from '../realtime/realtime.service';
import { UsersService } from '../users/users.service';
import { ChatMediaService, MediaView } from './chat-media.service';
import { ChatsQuery, MessagesQuery, ReportDto, SendMessageDto } from './chat.dto';

type Tx = Parameters<Parameters<Db['transaction']>[0]>[0];

export interface ConversationView {
  id: string;
  /** Which side the viewer is on: as a buyer, or as the shop. */
  side: ChatSide;
  /** The other side: the shop (name, logo) for a buyer; the buyer's name for a shop. Never a phone. */
  peer: { name: string; logoUrl: string | null; shopId: string | null };
  last: { seq: number; kind: MessageKind; text: string; card: 'product' | 'order' | null; fromMe: boolean; at: string } | null;
  unread: number;
  lastSeq: number;
  myReadSeq: number;
  /** The other side's marks: my messages up to these numbers reached their phone / were read. */
  peerDeliveredSeq: number;
  peerReadSeq: number;
  blockedByMe: boolean;
  blockedByPeer: boolean;
  /** False when the platform owner blocked the shop: the conversation is read-only. */
  shopActive: boolean;
  updatedAt: string | null;
}

export interface MessageView {
  id: string;
  conversationId: string;
  seq: number;
  side: ChatSide;
  fromMe: boolean;
  kind: MessageKind;
  text: string;
  media: MediaView | null;
  product: { id: string; title: string; price: number; photoUrl: string | null; available: boolean } | null;
  order: { id: string; number: number; status: OrderStatus; total: number } | null;
  /** The sender's own id of the message (only for the sender, to match a message waiting to be sent). */
  clientId: string | null;
  createdAt: string;
}

interface Member {
  conv: ConversationRow;
  side: ChatSide;
  shop: { id: string; name: string; logo: string | null; status: string; active: boolean; ownerUserId: string | null };
  buyerName: string;
  peerUserId: string | null;
}

const PREVIEW = 200;
const TYPING_EVERY_MS = 2_000;

const isUniqueViolation = (error: unknown) => {
  const e = error as { code?: string; cause?: { code?: string } };
  return e?.code === '23505' || e?.cause?.code === '23505';
};
const notFound = () => errors.notFound('Conversation');
const chatBlocked = () => new ApiError('chat_blocked', HttpStatus.FORBIDDEN, 'This conversation is blocked');
const shopBlocked = () => new ApiError('shop_blocked', HttpStatus.FORBIDDEN, 'The shop is blocked by the platform');

/**
 * Chat between a buyer and a shop (spec, section 5).
 *
 * - One conversation per buyer and shop; product and order cards travel on messages.
 * - Only the two sides see a conversation: every request finds the viewer's side from the
 *   database (the buyer, or the seller who owns the shop) — anyone else gets "not found".
 * - A shop may start a conversation only with a buyer who ordered from it (owner's decision).
 * - Messages are numbered per conversation; "delivered" and "read" are one number per side.
 * - Sending is idempotent: the app's clientId makes a repeat after a dropped connection harmless.
 * - Real time over the WebSocket, push for phones where the app is closed (never with the text).
 */
@Injectable()
export class ChatService implements OnModuleInit {
  private readonly typingAt = new Map<string, number>();

  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly usersService: UsersService,
    private readonly productsService: ProductsService,
    private readonly images: MediaService,
    private readonly files: ChatMediaService,
    private readonly realtime: RealtimeService,
    private readonly push: PushService,
  ) {}

  onModuleInit(): void {
    this.realtime.handle('typing', (userId, frame) => this.typing(userId, frame.conversationId));
    this.realtime.handle('delivered', async (userId, frame) => {
      if (typeof frame.conversationId === 'string' && isUUID(frame.conversationId) && Number.isSafeInteger(frame.seq)) {
        await this.markDelivered(userId, frame.conversationId, frame.seq as number);
      }
    });
  }

  // ---- conversations -------------------------------------------------------------------------

  /** A buyer opens the conversation with a shop: any shop in the catalog, or one they ordered from. */
  async openAsBuyer(user: AuthUser, shopId: string): Promise<ConversationView> {
    const [shop] = await this.db.select().from(shops).where(eq(shops.id, shopId)).limit(1);
    if (!shop) throw errors.notFound('Shop');
    if (shop.ownerUserId === user.id) throw new ApiError('own_shop', HttpStatus.BAD_REQUEST, 'This is your own shop');
    const existing = await this.find(user.id, shopId);
    if (existing) return this.get(user, existing.id);

    const [visible] = await this.db
      .select({ id: shops.id })
      .from(shops)
      .where(and(eq(shops.id, shopId), shopVisible))
      .limit(1);
    if (!visible) {
      // A hidden (unpaid) shop still talks to the people who ordered from it; a blocked one does not.
      const [ordered] = await this.db
        .select({ id: orders.id })
        .from(orders)
        .where(and(eq(orders.buyerId, user.id), eq(orders.shopId, shopId)))
        .limit(1);
      if (!ordered || shop.status === 'blocked') throw errors.notFound('Shop');
    }
    return this.get(user, await this.create(user.id, shopId));
  }

  /** The shop opens the conversation with the buyer of one of its orders (writing first is allowed only so). */
  async openAsShop(user: AuthUser, orderId: string): Promise<ConversationView> {
    const shop = await this.productsService.shopFor(user.id, true);
    const [order] = await this.db
      .select({ buyerId: orders.buyerId })
      .from(orders)
      .where(and(eq(orders.id, orderId), eq(orders.shopId, shop.id)))
      .limit(1);
    if (!order) throw errors.notFound('Order');
    const existing = await this.find(order.buyerId, shop.id);
    return this.get(user, existing?.id ?? (await this.create(order.buyerId, shop.id)));
  }

  async get(user: AuthUser, id: string): Promise<ConversationView> {
    const m = await this.member(user.id, id);
    const [last] = await this.db
      .select()
      .from(messages)
      .where(and(eq(messages.conversationId, id), eq(messages.seq, m.conv.lastSeq)))
      .limit(1);
    return this.conversationView(m, last ?? null);
  }

  /** The viewer's conversations (as a buyer and, for a seller, as the shop), latest first. Empty ones are left out. */
  async list(user: AuthUser, q: ChatsQuery): Promise<{ items: ConversationView[]; hasMore: boolean }> {
    const shop = user.role === 'seller' ? await this.usersService.shopOf(user.id) : null;
    const mine = shop ? or(eq(conversations.buyerId, user.id), eq(conversations.shopId, shop.id))! : eq(conversations.buyerId, user.id);
    const last = alias(messages, 'last_message');
    const rows = await this.db
      .select({
        conv: conversations,
        shopName: shops.name,
        shopLogo: shops.logo,
        shopStatus: shops.status,
        shopUntil: shops.subscriptionUntil,
        ownerUserId: shops.ownerUserId,
        buyerName: users.name,
        last,
      })
      .from(conversations)
      .innerJoin(shops, eq(shops.id, conversations.shopId))
      .innerJoin(users, eq(users.id, conversations.buyerId))
      .leftJoin(last, and(eq(last.conversationId, conversations.id), eq(last.seq, conversations.lastSeq)))
      .where(and(mine, gt(conversations.lastSeq, 0)))
      .orderBy(desc(conversations.lastMessageAt), desc(conversations.id))
      .limit(q.limit + 1)
      .offset(q.offset);

    const members = rows.slice(0, q.limit).map((r) => ({ member: this.toMember(user.id, r), last: r.last }));
    // The list reached the phone: everything in it counts as delivered.
    for (const { member } of members) await this.markDelivered(user.id, member.conv.id, member.conv.lastSeq, member);
    return { items: members.map(({ member, last: l }) => this.conversationView(member, l)), hasMore: rows.length > q.limit };
  }

  /** Conversations with unread messages: the badge on the Chats tab and the background check. */
  async unreadCount(userId: string, role: string): Promise<number> {
    const shop = role === 'seller' ? await this.usersService.shopOf(userId) : null;
    const asBuyer = and(eq(conversations.buyerId, userId), gt(conversations.lastSeq, conversations.buyerReadSeq))!;
    const where = shop ? or(asBuyer, and(eq(conversations.shopId, shop.id), gt(conversations.lastSeq, conversations.shopReadSeq)))! : asBuyer;
    const [{ n }] = await this.db.select({ n: count() }).from(conversations).where(where);
    return n;
  }

  // ---- messages ------------------------------------------------------------------------------

  async messages(
    user: AuthUser,
    id: string,
    q: MessagesQuery,
  ): Promise<{ items: MessageView[]; hasMore: boolean; lastSeq: number; peerDeliveredSeq: number; peerReadSeq: number }> {
    const m = await this.member(user.id, id);
    let rows: MessageRow[];
    let hasMore: boolean;
    if (q.after !== undefined) {
      rows = await this.db
        .select()
        .from(messages)
        .where(and(eq(messages.conversationId, id), gt(messages.seq, q.after)))
        .orderBy(asc(messages.seq))
        .limit(q.limit + 1);
      hasMore = rows.length > q.limit;
      rows = rows.slice(0, q.limit);
    } else {
      const before = q.before ?? m.conv.lastSeq + 1;
      rows = await this.db
        .select()
        .from(messages)
        .where(and(eq(messages.conversationId, id), lt(messages.seq, before)))
        .orderBy(desc(messages.seq))
        .limit(q.limit + 1);
      hasMore = rows.length > q.limit;
      rows = rows.slice(0, q.limit).reverse();
    }
    const newest = rows.at(-1)?.seq ?? 0;
    if (newest > 0) await this.markDelivered(user.id, id, newest, m);
    const peer = this.peerMarks(m);
    return { items: await this.views(rows, m.side), hasMore, lastSeq: m.conv.lastSeq, ...peer };
  }

  async send(user: AuthUser, id: string, dto: SendMessageDto): Promise<{ message: MessageView; created: boolean }> {
    let outcome: { row: MessageRow; created: boolean; member: Member };
    try {
      outcome = await this.db.transaction(async (tx) => {
        // The conversation row is the lock: messages of one conversation are numbered one by one.
        const m = await this.member(user.id, id, tx, true);
        const [repeat] = await tx
          .select()
          .from(messages)
          .where(and(eq(messages.senderId, user.id), eq(messages.clientId, dto.clientId)))
          .limit(1);
        if (repeat) {
          if (repeat.conversationId !== id) throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'clientId is already used', { fields: ['clientId'] });
          return { row: repeat, created: false, member: m };
        }
        if (m.shop.status === 'blocked') throw shopBlocked();
        if (m.conv.blockedByBuyerAt || m.conv.blockedByShopAt) throw chatBlocked();

        let media: ChatMediaRow | undefined;
        if (dto.mediaId) {
          [media] = await tx
            .select()
            .from(chatMedia)
            .where(
              and(
                eq(chatMedia.id, dto.mediaId),
                eq(chatMedia.conversationId, id),
                eq(chatMedia.uploaderId, user.id),
                eq(chatMedia.attached, false),
                isNull(chatMedia.deletedAt),
              ),
            )
            .limit(1);
          if (!media) throw new ApiError('invalid_media', HttpStatus.BAD_REQUEST, 'Upload the file to this conversation first');
        }
        if (dto.productId) {
          const [p] = await tx
            .select({ id: products.id })
            .from(products)
            .where(and(eq(products.id, dto.productId), eq(products.shopId, m.conv.shopId), ne(products.status, 'deleted')))
            .limit(1);
          if (!p) throw errors.notFound('Product');
        }
        if (dto.orderId) {
          const [o] = await tx
            .select({ id: orders.id })
            .from(orders)
            .where(and(eq(orders.id, dto.orderId), eq(orders.buyerId, m.conv.buyerId), eq(orders.shopId, m.conv.shopId)))
            .limit(1);
          if (!o) throw errors.notFound('Order');
        }
        const text = dto.text?.trim() ?? '';
        if (!text && !media && !dto.productId && !dto.orderId) {
          throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'A message needs text, a file or a card', { fields: ['text'] });
        }

        const seq = m.conv.lastSeq + 1;
        const now = new Date();
        // Writing means the sender has seen everything before: their own unread counter is zero.
        const marks =
          m.side === 'buyer'
            ? { buyerReadSeq: seq, buyerDeliveredSeq: seq }
            : { shopReadSeq: seq, shopDeliveredSeq: seq };
        await tx
          .update(conversations)
          .set({ lastSeq: seq, lastMessageAt: now, ...marks })
          .where(eq(conversations.id, id));
        const [row] = await tx
          .insert(messages)
          .values({
            conversationId: id,
            seq,
            senderId: user.id,
            side: m.side,
            kind: media?.kind ?? 'text',
            text,
            mediaId: media?.id ?? null,
            productId: dto.productId ?? null,
            orderId: dto.orderId ?? null,
            clientId: dto.clientId,
            createdAt: now,
          })
          .returning();
        if (media) await tx.update(chatMedia).set({ attached: true }).where(eq(chatMedia.id, media.id));
        return { row, created: true, member: { ...m, conv: { ...m.conv, lastSeq: seq, ...marks } } };
      });
    } catch (error) {
      if (!isUniqueViolation(error)) throw error;
      // The same message arrived twice at the very same moment: both requests get the one message.
      const [repeat] = await this.db
        .select()
        .from(messages)
        .where(and(eq(messages.senderId, user.id), eq(messages.clientId, dto.clientId)))
        .limit(1);
      if (!repeat || repeat.conversationId !== id) throw error;
      return { message: (await this.views([repeat], (await this.member(user.id, id)).side))[0], created: false };
    }

    const { row, created, member: m } = outcome;
    if (created) this.announce(m, row);
    return { message: (await this.views([row], m.side))[0], created };
  }

  /** The viewer has read the conversation up to message [seq]. */
  async markRead(user: AuthUser, id: string, seq: number): Promise<{ readSeq: number }> {
    const m = await this.member(user.id, id);
    const target = Math.min(seq, m.conv.lastSeq);
    const buyer = m.side === 'buyer';
    const read = buyer ? conversations.buyerReadSeq : conversations.shopReadSeq;
    const delivered = buyer ? conversations.buyerDeliveredSeq : conversations.shopDeliveredSeq;
    const [row] = await this.db
      .update(conversations)
      .set(
        buyer
          ? { buyerReadSeq: sql`greatest(${read}, ${target})`, buyerDeliveredSeq: sql`greatest(${delivered}, ${target})` }
          : { shopReadSeq: sql`greatest(${read}, ${target})`, shopDeliveredSeq: sql`greatest(${delivered}, ${target})` },
      )
      .where(and(eq(conversations.id, id), lt(read, target)))
      .returning();
    if (!row) return { readSeq: buyer ? m.conv.buyerReadSeq : m.conv.shopReadSeq };
    const marks = buyer ? { deliveredSeq: row.buyerDeliveredSeq, readSeq: row.buyerReadSeq } : { deliveredSeq: row.shopDeliveredSeq, readSeq: row.shopReadSeq };
    this.realtime.send(m.peerUserId, { t: 'receipt', conversationId: id, ...marks });
    // The viewer's other phones clear the unread counter too.
    this.realtime.send(user.id, { t: 'read', conversationId: id, seq: marks.readSeq });
    return { readSeq: marks.readSeq };
  }

  /** Messages up to [seq] reached the viewer's phone (from a list, a page or a WebSocket ack). */
  async markDelivered(userId: string, id: string, seq: number, known?: Member): Promise<void> {
    const m = known ?? (await this.member(userId, id));
    const buyer = m.side === 'buyer';
    const current = buyer ? m.conv.buyerDeliveredSeq : m.conv.shopDeliveredSeq;
    const target = Math.min(seq, m.conv.lastSeq);
    if (target <= current) return;
    const delivered = buyer ? conversations.buyerDeliveredSeq : conversations.shopDeliveredSeq;
    const [row] = await this.db
      .update(conversations)
      .set(buyer ? { buyerDeliveredSeq: sql`greatest(${delivered}, ${target})` } : { shopDeliveredSeq: sql`greatest(${delivered}, ${target})` })
      .where(and(eq(conversations.id, id), lt(delivered, target)))
      .returning();
    if (!row) return;
    const marks = buyer ? { deliveredSeq: row.buyerDeliveredSeq, readSeq: row.buyerReadSeq } : { deliveredSeq: row.shopDeliveredSeq, readSeq: row.shopReadSeq };
    this.realtime.send(m.peerUserId, { t: 'receipt', conversationId: id, ...marks });
  }

  /** Blocks or unblocks the other side in this conversation. While blocked, nobody writes in it. */
  async setBlocked(user: AuthUser, id: string, blocked: boolean): Promise<ConversationView> {
    const m = await this.member(user.id, id);
    const at = blocked ? new Date() : null;
    await this.db
      .update(conversations)
      .set(m.side === 'buyer' ? { blockedByBuyerAt: at } : { blockedByShopAt: at })
      .where(eq(conversations.id, id));
    this.realtime.send(m.peerUserId, { t: 'conversation', conversationId: id });
    this.realtime.send(user.id, { t: 'conversation', conversationId: id });
    return this.get(user, id);
  }

  /** Uploads a photo, video or voice message for a message that follows. */
  async upload(user: AuthUser, id: string, req: Request, res: Response): Promise<MediaView> {
    const m = await this.member(user.id, id);
    if (m.shop.status === 'blocked') throw shopBlocked();
    if (m.conv.blockedByBuyerAt || m.conv.blockedByShopAt) throw chatBlocked();
    const input = await this.files.receive(req, res);
    return this.files.view(await this.files.store(id, user.id, input))!;
  }

  /** A complaint about a conversation, a message, a shop or a product. One open complaint per target. */
  async report(user: AuthUser, dto: ReportDto): Promise<void> {
    switch (dto.targetType) {
      case 'conversation':
        await this.member(user.id, dto.targetId);
        break;
      case 'message': {
        const [msg] = await this.db.select({ conversationId: messages.conversationId }).from(messages).where(eq(messages.id, dto.targetId)).limit(1);
        if (!msg) throw errors.notFound('Message');
        await this.member(user.id, msg.conversationId).catch(() => {
          throw errors.notFound('Message');
        });
        break;
      }
      case 'shop': {
        const [shop] = await this.db.select({ id: shops.id }).from(shops).where(eq(shops.id, dto.targetId)).limit(1);
        if (!shop) throw errors.notFound('Shop');
        break;
      }
      case 'product': {
        const [p] = await this.db
          .select({ id: products.id })
          .from(products)
          .where(and(eq(products.id, dto.targetId), ne(products.status, 'deleted')))
          .limit(1);
        if (!p) throw errors.notFound('Product');
        break;
      }
      case 'review': {
        // Only a review people can see now (a hidden one is already dealt with).
        const [r] = await this.db
          .select({ id: reviews.id })
          .from(reviews)
          .where(and(eq(reviews.id, dto.targetId), isNull(reviews.hiddenAt)))
          .limit(1);
        if (!r) throw errors.notFound('Review');
        break;
      }
    }
    await this.db
      .insert(reports)
      .values({ reporterId: user.id, targetType: dto.targetType, targetId: dto.targetId, reason: dto.reason, note: dto.note ?? '' })
      .onConflictDoNothing();
  }

  /**
   * What the platform owner may read of a conversation after a complaint (owner's decision 3a):
   * the reported message with up to 10 messages on each side of it; for a complaint about the
   * whole conversation, the 21 messages before the complaint. Never the whole conversation.
   */
  async excerpt(conversationId: string, messageId: string | null, upTo: Date): Promise<{ focusSeq: number | null; messages: MessageView[] }> {
    let rows: MessageRow[];
    let focusSeq: number | null = null;
    if (messageId) {
      const [focus] = await this.db
        .select({ seq: messages.seq })
        .from(messages)
        .where(and(eq(messages.id, messageId), eq(messages.conversationId, conversationId)))
        .limit(1);
      if (!focus) return { focusSeq: null, messages: [] };
      focusSeq = focus.seq;
      rows = await this.db
        .select()
        .from(messages)
        .where(and(eq(messages.conversationId, conversationId), gt(messages.seq, focus.seq - 11), lt(messages.seq, focus.seq + 11)))
        .orderBy(asc(messages.seq));
    } else {
      rows = (
        await this.db
          .select()
          .from(messages)
          .where(and(eq(messages.conversationId, conversationId), lt(messages.createdAt, new Date(upTo.getTime() + 1000))))
          .orderBy(desc(messages.seq))
          .limit(21)
      ).reverse();
    }
    // Seen by neither side: no "mine" marks, no ids of messages waiting on a phone.
    const views = await this.views(rows, 'buyer');
    return { focusSeq, messages: views.map((v) => ({ ...v, fromMe: false, clientId: null })) };
  }

  // ---- inside --------------------------------------------------------------------------------

  private async typing(userId: string, conversationId: unknown): Promise<void> {
    if (typeof conversationId !== 'string' || !isUUID(conversationId)) return;
    const key = `${userId}:${conversationId}`;
    const now = Date.now();
    if ((this.typingAt.get(key) ?? 0) > now) return;
    this.typingAt.set(key, now + TYPING_EVERY_MS);
    if (this.typingAt.size > 20_000) for (const [k, until] of this.typingAt) if (until <= now) this.typingAt.delete(k);
    const m = await this.member(userId, conversationId);
    if (m.conv.blockedByBuyerAt || m.conv.blockedByShopAt) return;
    this.realtime.send(m.peerUserId, { t: 'typing', conversationId });
  }

  /** Real-time events to both sides (all their phones) and a push to the other side if their app is closed. */
  private announce(m: Member, row: MessageRow): void {
    void (async () => {
      const [forBuyer, forShop] = await Promise.all([this.views([row], 'buyer'), this.views([row], 'shop')]);
      this.realtime.send(m.conv.buyerId, { t: 'message', conversationId: m.conv.id, message: forBuyer[0] });
      this.realtime.send(m.shop.ownerUserId, { t: 'message', conversationId: m.conv.id, message: forShop[0] });
    })().catch(() => undefined);
    const data = { type: 'chat', conversationId: m.conv.id };
    if (m.side === 'buyer') this.push.notify(m.shop.ownerUserId, (lang) => pushTexts.chatToShop(lang), data, `chat-${m.conv.id}`);
    else this.push.notify(m.conv.buyerId, (lang) => pushTexts.chatToBuyer(lang, m.shop.name), data, `chat-${m.conv.id}`);
  }

  private async find(buyerId: string, shopId: string): Promise<ConversationRow | undefined> {
    const [row] = await this.db
      .select()
      .from(conversations)
      .where(and(eq(conversations.buyerId, buyerId), eq(conversations.shopId, shopId)))
      .limit(1);
    return row;
  }

  private async create(buyerId: string, shopId: string): Promise<string> {
    await this.db.insert(conversations).values({ buyerId, shopId }).onConflictDoNothing();
    return (await this.find(buyerId, shopId))!.id;
  }

  /** The viewer's side in the conversation, or "not found" for anyone who is not one of the two. */
  private async member(userId: string, id: string, tx: Db | Tx = this.db, lock = false): Promise<Member> {
    const query = tx
      .select({
        conv: conversations,
        shopName: shops.name,
        shopLogo: shops.logo,
        shopStatus: shops.status,
        shopUntil: shops.subscriptionUntil,
        ownerUserId: shops.ownerUserId,
        buyerName: users.name,
      })
      .from(conversations)
      .innerJoin(shops, eq(shops.id, conversations.shopId))
      .innerJoin(users, eq(users.id, conversations.buyerId))
      .where(eq(conversations.id, id))
      .limit(1);
    const [row] = lock ? await query.for('update', { of: conversations }) : await query;
    if (!row) throw notFound();
    return this.toMember(userId, row);
  }

  private toMember(
    userId: string,
    row: {
      conv: ConversationRow;
      shopName: string;
      shopLogo: string | null;
      shopStatus: string;
      shopUntil: Date | null;
      ownerUserId: string | null;
      buyerName: string;
    },
  ): Member {
    const side: ChatSide | null = row.conv.buyerId === userId ? 'buyer' : row.ownerUserId === userId ? 'shop' : null;
    if (!side) throw notFound();
    return {
      conv: row.conv,
      side,
      shop: {
        id: row.conv.shopId,
        name: row.shopName,
        logo: row.shopLogo,
        status: row.shopStatus,
        active: row.shopStatus !== 'blocked',
        ownerUserId: row.ownerUserId,
      },
      buyerName: row.buyerName,
      peerUserId: side === 'buyer' ? row.ownerUserId : row.conv.buyerId,
    };
  }

  private peerMarks(m: Member): { peerDeliveredSeq: number; peerReadSeq: number } {
    return m.side === 'buyer'
      ? { peerDeliveredSeq: m.conv.shopDeliveredSeq, peerReadSeq: m.conv.shopReadSeq }
      : { peerDeliveredSeq: m.conv.buyerDeliveredSeq, peerReadSeq: m.conv.buyerReadSeq };
  }

  private conversationView(m: Member, last: MessageRow | null): ConversationView {
    const buyer = m.side === 'buyer';
    const myReadSeq = buyer ? m.conv.buyerReadSeq : m.conv.shopReadSeq;
    return {
      id: m.conv.id,
      side: m.side,
      peer: buyer
        ? { name: m.shop.name, logoUrl: this.images.url(m.shop.logo), shopId: m.shop.id }
        : { name: m.buyerName, logoUrl: null, shopId: null },
      last: last
        ? {
            seq: last.seq,
            kind: last.kind,
            text: last.text.slice(0, PREVIEW),
            card: last.productId ? 'product' : last.orderId ? 'order' : null,
            fromMe: last.side === m.side,
            at: last.createdAt.toISOString(),
          }
        : null,
      unread: Math.max(0, m.conv.lastSeq - myReadSeq),
      lastSeq: m.conv.lastSeq,
      myReadSeq,
      ...this.peerMarks(m),
      blockedByMe: (buyer ? m.conv.blockedByBuyerAt : m.conv.blockedByShopAt) !== null,
      blockedByPeer: (buyer ? m.conv.blockedByShopAt : m.conv.blockedByBuyerAt) !== null,
      shopActive: m.shop.active,
      updatedAt: m.conv.lastMessageAt?.toISOString() ?? null,
    };
  }

  /** Message views with their files, product and order cards, loaded in a few queries for the whole page. */
  private async views(rows: MessageRow[], viewer: ChatSide): Promise<MessageView[]> {
    if (rows.length === 0) return [];
    const ids = <T>(pick: (r: MessageRow) => T | null) => [...new Set(rows.map(pick).filter((v): v is T => v !== null))];
    const mediaIds = ids((r) => r.mediaId);
    const productIds = ids((r) => r.productId);
    const orderIds = ids((r) => r.orderId);

    const media = new Map(
      mediaIds.length ? (await this.db.select().from(chatMedia).where(inArray(chatMedia.id, mediaIds))).map((r) => [r.id, r]) : [],
    );
    const productRows = productIds.length
      ? await this.db
          .select({
            id: products.id,
            title: products.title,
            priceTenge: products.priceTenge,
            available: sql<boolean>`(${productVisible})`,
          })
          .from(products)
          .innerJoin(shops, eq(shops.id, products.shopId))
          .where(inArray(products.id, productIds))
      : [];
    const photos = productIds.length
      ? await this.db
          .selectDistinctOn([productMedia.productId], { productId: productMedia.productId, thumbPath: productMedia.thumbPath })
          .from(productMedia)
          .where(inArray(productMedia.productId, productIds))
          .orderBy(productMedia.productId, asc(productMedia.sort))
      : [];
    const photoOf = new Map(photos.map((p) => [p.productId, p.thumbPath]));
    const product = new Map(
      productRows.map((p) => [
        p.id,
        {
          id: p.id,
          title: p.title,
          price: p.priceTenge / 100,
          photoUrl: this.images.url(photoOf.get(p.id) ?? null),
          available: p.available === true,
        },
      ]),
    );
    const order = new Map(
      orderIds.length
        ? (
            await this.db
              .select({ id: orders.id, number: orders.number, status: orders.status, totalTenge: orders.totalTenge })
              .from(orders)
              .where(inArray(orders.id, orderIds))
          ).map((o) => [o.id, { id: o.id, number: o.number, status: o.status, total: o.totalTenge / 100 }])
        : [],
    );

    return rows.map((r) => {
      const fromMe = r.side === viewer;
      return {
        id: r.id,
        conversationId: r.conversationId,
        seq: r.seq,
        side: r.side,
        fromMe,
        kind: r.kind,
        text: r.text,
        media: this.files.view(r.mediaId ? media.get(r.mediaId) : null),
        product: (r.productId && product.get(r.productId)) || null,
        order: (r.orderId && order.get(r.orderId)) || null,
        clientId: fromMe ? r.clientId : null,
        createdAt: r.createdAt.toISOString(),
      };
    });
  }
}

