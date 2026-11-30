import { HttpStatus, Inject, Injectable } from '@nestjs/common';
import { and, asc, count, desc, eq, inArray, SQL, sql } from 'drizzle-orm';
import { productVisible } from '../catalog/catalog.service';
import { ApiError, errors } from '../common/api-error';
import { normalizePhone } from '../common/phone';
import { DB, Db } from '../db/db.module';
import { orderEvents, orderItems, OrderRow, orders, OrderStatus, productMedia, products, productVariants, shops } from '../db/schema';
import { MediaService } from '../media/media.service';
import { ProductsService } from '../products/products.service';
import { pushTexts, PushService } from '../push/push.service';
import { RealtimeService } from '../realtime/realtime.service';
import { OwnReviewView, ReviewsService } from '../reviews/reviews';
import { ChangeOrderStatusDto, OrdersPageQuery, PlaceOrderDto, SellerOrdersQuery } from './orders.dto';

/** Orders a buyer may have waiting for the shop at once: enough for real shopping, too few to tie up a shop's stock. */
export const MAX_OPEN_ORDERS = 10;

/** What the shop may do next from each status. Delivered and cancelled are final. */
export const SELLER_MOVES: Record<OrderStatus, OrderStatus[]> = {
  new: ['confirmed', 'cancelled'],
  confirmed: ['shipping', 'cancelled'],
  shipping: ['delivered', 'cancelled'],
  delivered: [],
  cancelled: [],
};

const ACTIVE: OrderStatus[] = ['new', 'confirmed', 'shipping'];

type Viewer = 'buyer' | 'seller';
type Tx = Parameters<Parameters<Db['transaction']>[0]>[0];

export interface OrderShopRef {
  id: string;
  name: string;
  logoUrl: string | null;
}

export interface OrderItemView {
  productId: string;
  title: string;
  /** Manat at the moment of ordering. */
  price: number;
  qty: number;
  color: string | null;
  size: string | null;
  photoUrl: string | null;
}

export interface OrderEventView {
  status: OrderStatus;
  actor: string;
  note: string | null;
  at: string;
}

export interface OrderView {
  id: string;
  number: number;
  status: OrderStatus;
  shop: OrderShopRef;
  items: OrderItemView[];
  total: number;
  itemCount: number;
  customer: { name: string; phone: string; address: string; comment: string };
  cancelledBy: string | null;
  cancelReason: string | null;
  events: OrderEventView[];
  createdAt: string;
  updatedAt: string;
  /** What the viewer may do now, by the server's rules: the app shows exactly these buttons. */
  actions: OrderStatus[];
  /** The buyer's review of this order (day 8), with the shop's answer. */
  review: OwnReviewView | null;
  /** The buyer may write a review now: the order was handed over less than 30 days ago. */
  canReview: boolean;
}

export interface OrderSummary {
  id: string;
  number: number;
  status: OrderStatus;
  shop: OrderShopRef;
  total: number;
  itemCount: number;
  firstItem: { title: string; photoUrl: string | null } | null;
  /** Only in the shop's list. */
  customerName?: string;
  createdAt: string;
}

export interface OrdersPage {
  items: OrderSummary[];
  hasMore: boolean;
  total?: number;
}

const invalid = (field: string) => new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'Request has invalid fields', { fields: [field] });
const invalidChange = () =>
  new ApiError('invalid_status_change', HttpStatus.CONFLICT, 'The order has already moved on: reload it');

function isUniqueViolation(error: unknown): boolean {
  const e = error as { code?: string; cause?: { code?: string } };
  return e?.code === '23505' || e?.cause?.code === '23505';
}

/**
 * Orders (spec, section 4): one shop per order, prices taken from the database, stock reserved
 * at once and given back on cancel (decision of Day 5). Buyers see only their orders, a shop only
 * its own; every status change is written to the order's history.
 */
@Injectable()
export class OrdersService {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly products: ProductsService,
    private readonly media: MediaService,
    private readonly realtime: RealtimeService,
    private readonly push: PushService,
    private readonly reviews: ReviewsService,
  ) {}

  async place(buyerId: string, dto: PlaceOrderDto, clientKey?: string): Promise<{ order: OrderView; created: boolean }> {
    if (clientKey) {
      const existing = await this.byKey(buyerId, clientKey);
      if (existing) return { order: await this.view(existing, 'buyer'), created: false };
    }
    const phone = normalizePhone(dto.customerPhone);
    if (!phone) throw invalid('customerPhone');
    const lines = dto.items.map((i) => `${i.productId}|${i.color ?? ''}|${i.size ?? ''}`);
    if (new Set(lines).size !== lines.length) throw invalid('items');
    const [{ open }] = await this.db
      .select({ open: count() })
      .from(orders)
      .where(and(eq(orders.buyerId, buyerId), eq(orders.status, 'new')));
    if (open >= MAX_OPEN_ORDERS) {
      throw new ApiError('too_many_open_orders', HttpStatus.TOO_MANY_REQUESTS, 'Wait until the shops answer your orders');
    }

    try {
      const id = await this.db.transaction((tx) => this.insert(tx, buyerId, dto, phone, clientKey));
      const row = await this.row(id);
      this.announce(row, 'placed');
      return { order: await this.view(row, 'buyer'), created: true };
    } catch (error) {
      // The very same request arrived twice at once (a repeat after a dropped connection): both get one order.
      if (clientKey && isUniqueViolation(error)) {
        const existing = await this.byKey(buyerId, clientKey);
        if (existing) return { order: await this.view(existing, 'buyer'), created: false };
      }
      throw error;
    }
  }

  private async insert(tx: Tx, buyerId: string, dto: PlaceOrderDto, phone: string, clientKey?: string): Promise<string> {
    const ids = [...new Set(dto.items.map((i) => i.productId))];
    // Lock the products, always in the same order (by id): two buyers can't both take the last one,
    // and two orders with the same goods never wait for each other forever.
    const rows = await tx
      .select({
        id: products.id,
        shopId: products.shopId,
        title: products.title,
        priceTenge: products.priceTenge,
        stock: products.stock,
        shopOwner: shops.ownerUserId,
      })
      .from(products)
      .innerJoin(shops, eq(shops.id, products.shopId))
      .where(and(inArray(products.id, ids), productVisible))
      .orderBy(asc(products.id))
      .for('update', { of: products });
    const byId = new Map(rows.map((r) => [r.id, r]));
    const missing = ids.filter((id) => !byId.has(id));
    if (missing.length) {
      throw new ApiError('product_unavailable', HttpStatus.CONFLICT, 'Some products are no longer sold', { productIds: missing });
    }
    const shopIds = new Set(rows.map((r) => r.shopId));
    if (shopIds.size > 1) throw new ApiError('one_shop_per_order', HttpStatus.BAD_REQUEST, 'An order holds products of one shop only');
    if (rows[0].shopOwner === buyerId) throw new ApiError('own_shop', HttpStatus.BAD_REQUEST, 'You cannot order from your own shop');

    // Colours and sizes must be the product's own; a product without them takes none.
    const variants = await tx.select().from(productVariants).where(inArray(productVariants.productId, ids));
    for (const item of dto.items) {
      for (const [name, value] of [
        ['color', item.color],
        ['size', item.size],
      ] as const) {
        const allowed = variants.filter((v) => v.productId === item.productId && v.name === name).map((v) => v.value);
        const ok = allowed.length === 0 ? value === undefined : value !== undefined && allowed.includes(value);
        if (!ok) {
          throw new ApiError('invalid_variant', HttpStatus.BAD_REQUEST, `Choose one of the product's ${name}s`, { productId: item.productId, field: name });
        }
      }
    }

    const wanted = new Map<string, number>();
    for (const item of dto.items) wanted.set(item.productId, (wanted.get(item.productId) ?? 0) + item.qty);
    for (const [productId, qty] of wanted) {
      const available = byId.get(productId)!.stock;
      if (qty > available) throw new ApiError('out_of_stock', HttpStatus.CONFLICT, 'Not enough in stock', { productId, available });
    }
    // Reserved now (decision of Day 5); a cancelled order gives the goods back.
    for (const [productId, qty] of wanted) {
      await tx
        .update(products)
        .set({ stock: sql`${products.stock} - ${qty}` })
        .where(eq(products.id, productId));
    }

    const photos = await tx
      .selectDistinctOn([productMedia.productId], { productId: productMedia.productId, thumbPath: productMedia.thumbPath })
      .from(productMedia)
      .where(inArray(productMedia.productId, ids))
      .orderBy(productMedia.productId, asc(productMedia.sort), asc(productMedia.createdAt));
    const photoOf = new Map(photos.map((p) => [p.productId, p.thumbPath]));
    const total = dto.items.reduce((sum, i) => sum + byId.get(i.productId)!.priceTenge * i.qty, 0);

    const [order] = await tx
      .insert(orders)
      .values({
        buyerId,
        shopId: rows[0].shopId,
        totalTenge: total,
        customerName: dto.customerName,
        customerPhone: phone,
        address: dto.address,
        comment: dto.comment ?? '',
        clientKey: clientKey ?? null,
      })
      .returning({ id: orders.id });
    await tx.insert(orderItems).values(
      dto.items.map((i, sort) => ({
        orderId: order.id,
        productId: i.productId,
        title: byId.get(i.productId)!.title,
        priceTenge: byId.get(i.productId)!.priceTenge,
        qty: i.qty,
        color: i.color ?? null,
        size: i.size ?? null,
        photoPath: photoOf.get(i.productId) ?? null,
        sort,
      })),
    );
    await tx.insert(orderEvents).values({ orderId: order.id, status: 'new', actor: 'buyer' });
    return order.id;
  }

  async buyerOrders(buyerId: string, q: OrdersPageQuery): Promise<OrdersPage> {
    return this.page(eq(orders.buyerId, buyerId), q, 'buyer');
  }

  async buyerOrder(buyerId: string, id: string): Promise<OrderView> {
    return this.view(await this.row(id, eq(orders.buyerId, buyerId)), 'buyer');
  }

  /** The buyer may cancel only while the shop has not confirmed (decision of Day 5). */
  async cancelByBuyer(buyerId: string, id: string, reason?: string): Promise<OrderView> {
    await this.db.transaction(async (tx) => {
      const order = await this.lock(tx, and(eq(orders.id, id), eq(orders.buyerId, buyerId))!);
      if (order.status !== 'new') throw invalidChange();
      await this.cancel(tx, order.id, 'buyer', reason?.trim() || null);
    });
    const view = await this.buyerOrder(buyerId, id);
    this.announce(await this.row(id), 'cancelled-by-buyer');
    return view;
  }

  async sellerOrders(sellerId: string, q: SellerOrdersQuery): Promise<OrdersPage> {
    const shop = await this.products.shopFor(sellerId);
    const status =
      q.status === undefined ? undefined : q.status === 'active' ? inArray(orders.status, ACTIVE) : eq(orders.status, q.status);
    return this.page(and(eq(orders.shopId, shop.id), status)!, q, 'seller');
  }

  async sellerOrder(sellerId: string, id: string): Promise<OrderView> {
    const shop = await this.products.shopFor(sellerId);
    return this.view(await this.row(id, eq(orders.shopId, shop.id)), 'seller');
  }

  /** Counts for the seller's badge: how many orders wait for an answer, how many are in work. */
  async sellerSummary(sellerId: string): Promise<Record<'new' | 'confirmed' | 'shipping' | 'active', number>> {
    const shop = await this.products.shopFor(sellerId);
    const rows = await this.db
      .select({ status: orders.status, n: count() })
      .from(orders)
      .where(and(eq(orders.shopId, shop.id), inArray(orders.status, ACTIVE)))
      .groupBy(orders.status);
    const of = (s: OrderStatus) => rows.find((r) => r.status === s)?.n ?? 0;
    return { new: of('new'), confirmed: of('confirmed'), shipping: of('shipping'), active: of('new') + of('confirmed') + of('shipping') };
  }

  /** new → confirmed → shipping → delivered, or cancelled with a reason before delivery. */
  async changeBySeller(sellerId: string, id: string, dto: ChangeOrderStatusDto): Promise<OrderView> {
    const shop = await this.products.shopFor(sellerId, true);
    await this.db.transaction(async (tx) => {
      const order = await this.lock(tx, and(eq(orders.id, id), eq(orders.shopId, shop.id))!);
      if (!SELLER_MOVES[order.status].includes(dto.status)) throw invalidChange();
      if (dto.status === 'cancelled') {
        const reason = dto.reason?.trim();
        if (!reason) throw invalid('reason');
        await this.cancel(tx, order.id, 'seller', reason);
        return;
      }
      await tx.update(orders).set({ status: dto.status, updatedAt: new Date() }).where(eq(orders.id, order.id));
      await tx.insert(orderEvents).values({ orderId: order.id, status: dto.status, actor: 'seller' });
    });
    const view = await this.sellerOrder(sellerId, id);
    this.announce(await this.row(id), 'moved-by-shop');
    return view;
  }

  /**
   * Tells the other side at once: the shop's open apps get the new count of waiting orders, the
   * buyer's open apps the new status; a phone with the app closed gets a push (no names, no items).
   */
  private announce(order: OrderRow, what: 'placed' | 'cancelled-by-buyer' | 'moved-by-shop'): void {
    void (async () => {
      const [shop] = await this.db.select({ ownerUserId: shops.ownerUserId }).from(shops).where(eq(shops.id, order.shopId)).limit(1);
      const owner = shop?.ownerUserId ?? null;
      const [{ waiting }] = await this.db
        .select({ waiting: count() })
        .from(orders)
        .where(and(eq(orders.shopId, order.shopId), eq(orders.status, 'new')));
      const event = { t: 'order', id: order.id, number: order.number, status: order.status } as const;
      this.realtime.send(owner, { t: 'orders', waiting });
      this.realtime.send(owner, event);
      this.realtime.send(order.buyerId, event);
      // "as" tells the app which side's order page to open on tap.
      const forShop = { type: 'order', orderId: order.id, as: 'shop' };
      const forBuyer = { type: 'order', orderId: order.id, as: 'buyer' };
      if (what === 'placed') this.push.notify(owner, (lang) => pushTexts.newOrder(lang, order.number), forShop, `order-${order.id}`);
      if (what === 'cancelled-by-buyer') this.push.notify(owner, (lang) => pushTexts.cancelledByBuyer(lang, order.number), forShop, `order-${order.id}`);
      if (what === 'moved-by-shop') {
        this.push.notify(order.buyerId, (lang) => pushTexts.orderStatus(lang, order.number, order.status), forBuyer, `order-${order.id}`);
      }
    })().catch(() => undefined);
  }

  private async cancel(tx: Tx, orderId: string, by: Viewer, reason: string | null): Promise<void> {
    await tx
      .update(orders)
      .set({ status: 'cancelled', cancelledBy: by, cancelReason: reason, updatedAt: new Date() })
      .where(eq(orders.id, orderId));
    // The reserved goods go back on sale. Products are locked in id order, like when ordering.
    const lines = await tx
      .select({ productId: orderItems.productId, qty: sql<number>`sum(${orderItems.qty})`.mapWith(Number) })
      .from(orderItems)
      .where(eq(orderItems.orderId, orderId))
      .groupBy(orderItems.productId);
    if (lines.length) {
      await tx
        .select({ id: products.id })
        .from(products)
        .where(
          inArray(
            products.id,
            lines.map((l) => l.productId),
          ),
        )
        .orderBy(asc(products.id))
        .for('update');
      for (const line of lines) {
        await tx
          .update(products)
          .set({ stock: sql`least(${products.stock} + ${line.qty}, 1000000)` })
          .where(eq(products.id, line.productId));
      }
    }
    await tx.insert(orderEvents).values({ orderId, status: 'cancelled', actor: by, note: reason });
  }

  private async lock(tx: Tx, where: SQL): Promise<OrderRow> {
    const [row] = await tx.select().from(orders).where(where).for('update');
    if (!row) throw errors.notFound('Order');
    return row;
  }

  private async row(id: string, owner?: SQL): Promise<OrderRow> {
    const [row] = await this.db
      .select()
      .from(orders)
      .where(owner ? and(eq(orders.id, id), owner) : eq(orders.id, id))
      .limit(1);
    if (!row) throw errors.notFound('Order');
    return row;
  }

  private async byKey(buyerId: string, clientKey: string): Promise<OrderRow | undefined> {
    const [row] = await this.db
      .select()
      .from(orders)
      .where(and(eq(orders.buyerId, buyerId), eq(orders.clientKey, clientKey)))
      .limit(1);
    return row;
  }

  private async shopRefs(ids: string[]): Promise<Map<string, OrderShopRef>> {
    if (ids.length === 0) return new Map();
    const rows = await this.db.select({ id: shops.id, name: shops.name, logo: shops.logo }).from(shops).where(inArray(shops.id, ids));
    return new Map(rows.map((s) => [s.id, { id: s.id, name: s.name, logoUrl: this.media.url(s.logo) }]));
  }

  private async view(order: OrderRow, viewer: Viewer): Promise<OrderView> {
    const [items, events, shopsById] = await Promise.all([
      this.db.select().from(orderItems).where(eq(orderItems.orderId, order.id)).orderBy(asc(orderItems.sort)),
      this.db.select().from(orderEvents).where(eq(orderEvents.orderId, order.id)).orderBy(asc(orderEvents.id)),
      this.shopRefs([order.shopId]),
    ]);
    const delivered = order.status === 'delivered' ? (events.filter((e) => e.status === 'delivered').at(-1)?.createdAt ?? null) : null;
    const review = await this.reviews.forOrder(order.id, delivered);
    return {
      id: order.id,
      number: order.number,
      status: order.status,
      shop: shopsById.get(order.shopId)!,
      items: items.map((i) => ({
        productId: i.productId,
        title: i.title,
        price: i.priceTenge / 100,
        qty: i.qty,
        color: i.color,
        size: i.size,
        photoUrl: this.media.url(i.photoPath),
      })),
      total: order.totalTenge / 100,
      itemCount: items.reduce((n, i) => n + i.qty, 0),
      customer: { name: order.customerName, phone: order.customerPhone, address: order.address, comment: order.comment },
      cancelledBy: order.cancelledBy,
      cancelReason: order.cancelReason,
      events: events.map((e) => ({ status: e.status, actor: e.actor, note: e.note, at: e.createdAt.toISOString() })),
      createdAt: order.createdAt.toISOString(),
      updatedAt: order.updatedAt.toISOString(),
      actions: viewer === 'seller' ? SELLER_MOVES[order.status] : order.status === 'new' ? ['cancelled'] : [],
      review: review.review && (viewer === 'buyer' ? review.review : { ...review.review, canEdit: false }),
      canReview: viewer === 'buyer' && review.canReview,
    };
  }

  private async page(where: SQL, q: OrdersPageQuery, viewer: Viewer): Promise<OrdersPage> {
    const rows = await this.db
      .select()
      .from(orders)
      .where(where)
      .orderBy(desc(orders.createdAt), desc(orders.id))
      .limit(q.limit + 1)
      .offset(q.offset);
    const hasMore = rows.length > q.limit;
    const list = rows.slice(0, q.limit);
    const ids = list.map((o) => o.id);
    const [first, counts, shopsById] = await Promise.all([
      ids.length
        ? this.db
            .selectDistinctOn([orderItems.orderId], { orderId: orderItems.orderId, title: orderItems.title, photoPath: orderItems.photoPath })
            .from(orderItems)
            .where(inArray(orderItems.orderId, ids))
            .orderBy(orderItems.orderId, asc(orderItems.sort))
        : Promise.resolve([]),
      ids.length
        ? this.db
            .select({ orderId: orderItems.orderId, n: sql<number>`sum(${orderItems.qty})`.mapWith(Number) })
            .from(orderItems)
            .where(inArray(orderItems.orderId, ids))
            .groupBy(orderItems.orderId)
        : Promise.resolve([]),
      this.shopRefs([...new Set(list.map((o) => o.shopId))]),
    ]);
    const firstOf = new Map(first.map((f) => [f.orderId, f]));
    const countOf = new Map(counts.map((c) => [c.orderId, c.n]));
    const items = list.map((o) => {
      const f = firstOf.get(o.id);
      return {
        id: o.id,
        number: o.number,
        status: o.status,
        shop: shopsById.get(o.shopId)!,
        total: o.totalTenge / 100,
        itemCount: countOf.get(o.id) ?? 0,
        firstItem: f ? { title: f.title, photoUrl: this.media.url(f.photoPath) } : null,
        ...(viewer === 'seller' && { customerName: o.customerName }),
        createdAt: o.createdAt.toISOString(),
      };
    });
    if (q.offset > 0) return { items, hasMore };
    const total = hasMore ? (await this.db.select({ n: count() }).from(orders).where(where))[0].n : items.length;
    return { items, hasMore, total };
  }
}
