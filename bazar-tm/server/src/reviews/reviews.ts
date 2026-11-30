import { Body, Controller, Get, HttpCode, HttpStatus, Inject, Injectable, Param, Post, Put, Query } from '@nestjs/common';
import { Transform, Type } from 'class-transformer';
import { IsBoolean, IsInt, IsOptional, IsString, Length, Matches, Max, MaxLength, Min } from 'class-validator';
import { and, asc, count, desc, eq, inArray, isNull, SQL, sql } from 'drizzle-orm';
import { ratingOf, shopVisible } from '../catalog/catalog.service';
import { ApiError, errors } from '../common/api-error';
import { AuthUser, CurrentUser, Public, Roles } from '../common/auth-user';
import { RateLimit } from '../common/rate-limit';
import { UuidPipe } from '../common/uuid.pipe';
import { MULTILINE, Trim } from '../common/validation';
import { DB, Db } from '../db/db.module';
import { orderEvents, orderItems, orders, products, ReviewRow, reviews, shops, users } from '../db/schema';
import { ProductsService } from '../products/products.service';
import { pushTexts, PushService } from '../push/push.service';

/** A review can be written this long after the order was handed over. */
export const REVIEW_DAYS = 30;
const DAY_MS = 24 * 3600 * 1000;

export class ReviewDto {
  @IsInt()
  @Min(1)
  @Max(5)
  rating!: number;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(1000)
  @Matches(MULTILINE)
  text?: string;
}

export class ReplyDto {
  @Trim()
  @IsString()
  @Length(1, 1000)
  @Matches(MULTILINE)
  text!: string;
}

export class ReviewsQuery {
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(50)
  limit = 20;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(5000)
  offset = 0;
}

export class SellerReviewsQuery extends ReviewsQuery {
  /** Only the reviews still waiting for the shop's answer ("true" in the address). */
  @IsOptional()
  @Transform(({ value }: { value: unknown }) => value === true || value === 'true')
  @IsBoolean()
  unanswered?: boolean;
}

export interface ReviewView {
  id: string;
  rating: number;
  text: string;
  /** "Aýna O." — the first name and an initial, never the phone; null when the account is gone. */
  author: string | null;
  /** What was bought (titles, at most three). */
  products: string[];
  reply: { text: string; at: string } | null;
  edited: boolean;
  createdAt: string;
}

/** The buyer's own review in their order. */
export interface OwnReviewView extends ReviewView {
  canEdit: boolean;
}

/** The shop's view of a review of its order. */
export interface ShopReviewView extends ReviewView {
  orderId: string;
  orderNumber: number;
  /** Hidden by the platform owner after a complaint: buyers don't see it, it doesn't count. */
  hidden: boolean;
  canReply: boolean;
}

/** "Aýna Orazowa" → "Aýna O.": enough to feel real, too little to find the person. */
export function shortName(name: string | null | undefined): string | null {
  if (!name) return null;
  const [first, second] = name.trim().split(/\s+/);
  return second ? `${first} ${second.charAt(0).toUpperCase()}.` : first;
}

type Tx = Parameters<Parameters<Db['transaction']>[0]>[0];
const visible = isNull(reviews.hiddenAt);

/**
 * Reviews (spec, section 4; owner's decisions of day 8): after a delivered order the buyer gives
 * 1 to 5 stars and a text; it is shown at once. The shop answers once. The buyer may change the
 * review until the shop has answered. The owner hides a review after a complaint. The ratings of
 * the shop and of the order's products are counted again from the reviews on every change.
 */
@Injectable()
export class ReviewsService {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly productsService: ProductsService,
    private readonly push: PushService,
  ) {}

  /** For the buyer's order page: their review and whether they may write or change it. */
  async forOrder(orderId: string, deliveredAt: Date | null): Promise<{ review: OwnReviewView | null; canReview: boolean }> {
    const [row] = await this.db.select().from(reviews).where(eq(reviews.orderId, orderId)).limit(1);
    const inTime = deliveredAt !== null && Date.now() - deliveredAt.getTime() <= REVIEW_DAYS * DAY_MS;
    if (!row) return { review: null, canReview: inTime };
    const [view] = await this.views([row]);
    return { review: { ...view, canEdit: row.reply === null }, canReview: false };
  }

  async write(buyer: AuthUser, orderId: string, dto: ReviewDto): Promise<OwnReviewView> {
    const created = await this.db.transaction(async (tx) => {
      const [order] = await tx
        .select()
        .from(orders)
        .where(and(eq(orders.id, orderId), eq(orders.buyerId, buyer.id)))
        .for('update')
        .limit(1);
      // Someone else's order is "not found", like on every order page.
      if (!order) throw errors.notFound('Order');
      if (order.status !== 'delivered') throw new ApiError('review_not_allowed', HttpStatus.CONFLICT, 'Reviews are for delivered orders');
      const [existing] = await tx.select().from(reviews).where(eq(reviews.orderId, orderId)).limit(1);
      const text = dto.text ?? '';
      if (existing) {
        if (existing.reply !== null) throw new ApiError('review_locked', HttpStatus.CONFLICT, 'The shop has answered: the review can no longer change');
        await tx.update(reviews).set({ rating: dto.rating, text, updatedAt: new Date() }).where(eq(reviews.id, existing.id));
      } else {
        const deliveredAt = await this.deliveredAt(tx, orderId);
        if (!deliveredAt || Date.now() - deliveredAt.getTime() > REVIEW_DAYS * DAY_MS) {
          throw new ApiError('review_not_allowed', HttpStatus.CONFLICT, `Reviews are written within ${REVIEW_DAYS} days of delivery`);
        }
        await tx.insert(reviews).values({ orderId, shopId: order.shopId, buyerId: buyer.id, rating: dto.rating, text });
      }
      await this.recount(tx, order.shopId, orderId);
      return { shopId: order.shopId, isNew: !existing, number: order.number };
    });
    if (created.isNew) {
      const [shop] = await this.db.select({ ownerUserId: shops.ownerUserId }).from(shops).where(eq(shops.id, created.shopId)).limit(1);
      this.push.notify(shop?.ownerUserId, (lang) => pushTexts.newReview(lang, dto.rating, created.number), { type: 'reviews' }, `review:${orderId}`);
    }
    const [row] = await this.db.select().from(reviews).where(eq(reviews.orderId, orderId)).limit(1);
    const [view] = await this.views([row]);
    return { ...view, canEdit: row.reply === null };
  }

  async reply(seller: AuthUser, reviewId: string, dto: ReplyDto): Promise<ShopReviewView> {
    const shop = await this.productsService.shopFor(seller.id, true);
    const [answered] = await this.db
      .update(reviews)
      .set({ reply: dto.text, repliedAt: new Date() })
      .where(and(eq(reviews.id, reviewId), eq(reviews.shopId, shop.id), isNull(reviews.reply)))
      .returning();
    if (!answered) {
      const [mine] = await this.db
        .select({ id: reviews.id })
        .from(reviews)
        .where(and(eq(reviews.id, reviewId), eq(reviews.shopId, shop.id)))
        .limit(1);
      if (!mine) throw errors.notFound('Review');
      throw new ApiError('already_replied', HttpStatus.CONFLICT, 'The shop has already answered this review');
    }
    this.push.notify(answered.buyerId, (lang) => pushTexts.reviewReply(lang, shop.name), { type: 'order', orderId: answered.orderId, as: 'buyer' }, `reply:${reviewId}`);
    return (await this.shopViews([answered]))[0];
  }

  async shopReviews(shopId: string, q: ReviewsQuery) {
    const [shop] = await this.db
      .select({ sum: shops.ratingSum, n: shops.ratingCount })
      .from(shops)
      .where(and(eq(shops.id, shopId), shopVisible))
      .limit(1);
    if (!shop) throw errors.notFound('Shop');
    const where = and(eq(reviews.shopId, shopId), visible)!;
    const page = await this.page(where, q);
    if (q.offset > 0) return page;
    const stars = await this.db
      .select({ rating: reviews.rating, n: count() })
      .from(reviews)
      .where(where)
      .groupBy(reviews.rating);
    return {
      ...page,
      summary: { ...ratingOf(shop.sum, shop.n), stars: [1, 2, 3, 4, 5].map((s) => stars.find((r) => r.rating === s)?.n ?? 0) },
    };
  }

  async productReviews(productId: string, q: ReviewsQuery) {
    const [product] = await this.db
      .select({ sum: products.ratingSum, n: products.ratingCount })
      .from(products)
      .innerJoin(shops, eq(shops.id, products.shopId))
      .where(and(eq(products.id, productId), eq(products.status, 'active'), isNull(products.moderationHiddenAt), shopVisible))
      .limit(1);
    if (!product) throw errors.notFound('Product');
    // Written out: inside a one-table select Drizzle leaves "order_id" unqualified, and in the
    // subquery it would then mean order_items' own column.
    const withProduct = sql`exists (select 1 from order_items oi where oi.order_id = "reviews"."order_id" and oi.product_id = ${productId})`;
    const page = await this.page(and(visible, withProduct)!, q);
    return q.offset > 0 ? page : { ...page, summary: ratingOf(product.sum, product.n) };
  }

  async sellerReviews(seller: AuthUser, q: SellerReviewsQuery) {
    const shop = await this.productsService.shopFor(seller.id);
    const conditions: SQL[] = [eq(reviews.shopId, shop.id)];
    if (q.unanswered) conditions.push(isNull(reviews.reply), visible);
    const rows = await this.db
      .select()
      .from(reviews)
      .where(and(...conditions))
      .orderBy(desc(reviews.createdAt), desc(reviews.id))
      .limit(q.limit + 1)
      .offset(q.offset);
    const [{ waiting }] = await this.db
      .select({ waiting: count() })
      .from(reviews)
      .where(and(eq(reviews.shopId, shop.id), isNull(reviews.reply), visible));
    return {
      items: await this.shopViews(rows.slice(0, q.limit)),
      hasMore: rows.length > q.limit,
      unanswered: waiting,
      rating: ratingOf(shop.ratingSum, shop.ratingCount),
    };
  }

  /** The owner hides a review after a complaint: it stops counting at once. */
  async hide(reviewId: string, reason: string): Promise<boolean> {
    return this.db.transaction(async (tx) => {
      const [row] = await tx
        .update(reviews)
        .set({ hiddenAt: new Date(), hiddenReason: reason.slice(0, 300) })
        .where(and(eq(reviews.id, reviewId), isNull(reviews.hiddenAt)))
        .returning();
      if (!row) return false;
      await this.recount(tx, row.shopId, row.orderId);
      return true;
    });
  }

  async row(id: string): Promise<ReviewRow | null> {
    const [row] = await this.db.select().from(reviews).where(eq(reviews.id, id)).limit(1);
    return row ?? null;
  }

  // ---- inside ------------------------------------------------------------------------------------

  private async deliveredAt(tx: Tx | Db, orderId: string): Promise<Date | null> {
    const [event] = await tx
      .select({ at: orderEvents.createdAt })
      .from(orderEvents)
      .where(and(eq(orderEvents.orderId, orderId), eq(orderEvents.status, 'delivered')))
      .orderBy(desc(orderEvents.id))
      .limit(1);
    return event?.at ?? null;
  }

  /**
   * Counts the shop's and the order's products' ratings again from their visible reviews: no
   * running totals that could drift after an edit or a hidden review.
   */
  private async recount(tx: Tx, shopId: string, orderId: string): Promise<void> {
    await tx.execute(sql`
      UPDATE shops SET
        rating_sum = coalesce((SELECT sum(r.rating) FROM reviews r WHERE r.shop_id = ${shopId} AND r.hidden_at IS NULL), 0),
        rating_count = (SELECT count(*) FROM reviews r WHERE r.shop_id = ${shopId} AND r.hidden_at IS NULL)
      WHERE id = ${shopId}`);
    await tx.execute(sql`
      UPDATE products p SET
        rating_sum = coalesce((SELECT sum(r.rating) FROM reviews r WHERE r.hidden_at IS NULL
          AND EXISTS (SELECT 1 FROM order_items oi WHERE oi.order_id = r.order_id AND oi.product_id = p.id)), 0),
        rating_count = (SELECT count(*) FROM reviews r WHERE r.hidden_at IS NULL
          AND EXISTS (SELECT 1 FROM order_items oi WHERE oi.order_id = r.order_id AND oi.product_id = p.id))
      WHERE p.id IN (SELECT product_id FROM order_items WHERE order_id = ${orderId})`);
  }

  private async page(where: SQL, q: ReviewsQuery) {
    const rows = await this.db
      .select()
      .from(reviews)
      .where(where)
      .orderBy(desc(reviews.createdAt), desc(reviews.id))
      .limit(q.limit + 1)
      .offset(q.offset);
    return { items: await this.views(rows.slice(0, q.limit)), hasMore: rows.length > q.limit };
  }

  private async views(rows: ReviewRow[]): Promise<ReviewView[]> {
    if (rows.length === 0) return [];
    const buyerIds = [...new Set(rows.map((r) => r.buyerId).filter((id): id is string => id !== null))];
    const names = new Map(
      buyerIds.length ? (await this.db.select({ id: users.id, name: users.name }).from(users).where(inArray(users.id, buyerIds))).map((u) => [u.id, u.name]) : [],
    );
    const items = await this.db
      .select({ orderId: orderItems.orderId, title: orderItems.title })
      .from(orderItems)
      .where(inArray(orderItems.orderId, rows.map((r) => r.orderId)))
      .orderBy(asc(orderItems.sort));
    return rows.map((r) => ({
      id: r.id,
      rating: r.rating,
      text: r.text,
      author: shortName(r.buyerId ? names.get(r.buyerId) : null),
      products: [...new Set(items.filter((i) => i.orderId === r.orderId).map((i) => i.title))].slice(0, 3),
      reply: r.reply === null ? null : { text: r.reply, at: r.repliedAt!.toISOString() },
      // Both are the same moment when the review is written; a change moves updatedAt on.
      edited: r.updatedAt.getTime() > r.createdAt.getTime(),
      createdAt: r.createdAt.toISOString(),
    }));
  }

  private async shopViews(rows: ReviewRow[]): Promise<ShopReviewView[]> {
    const views = await this.views(rows);
    const numbers = new Map(
      rows.length
        ? (await this.db.select({ id: orders.id, number: orders.number }).from(orders).where(inArray(orders.id, rows.map((r) => r.orderId)))).map((o) => [
            o.id,
            o.number,
          ])
        : [],
    );
    return views.map((v, i) => ({
      ...v,
      orderId: rows[i].orderId,
      orderNumber: numbers.get(rows[i].orderId) ?? 0,
      hidden: rows[i].hiddenAt !== null,
      canReply: rows[i].reply === null && rows[i].hiddenAt === null,
    }));
  }
}

/** The buyer writes or changes the review of their delivered order. */
@Controller('orders')
export class OrderReviewController {
  constructor(private readonly reviewsService: ReviewsService) {}

  @Put(':id/review')
  @RateLimit({ name: 'review', limit: 30, windowMs: 3600_000 })
  write(@CurrentUser() user: AuthUser, @Param('id', new UuidPipe('Order')) id: string, @Body() dto: ReviewDto): Promise<OwnReviewView> {
    return this.reviewsService.write(user, id, dto);
  }
}

/** Reviews in the catalog, for everyone (like the products). */
@Public()
@Controller('catalog')
export class CatalogReviewsController {
  constructor(private readonly reviewsService: ReviewsService) {}

  @Get('shops/:id/reviews')
  shop(@Param('id', new UuidPipe('Shop')) id: string, @Query() q: ReviewsQuery) {
    return this.reviewsService.shopReviews(id, q);
  }

  @Get('products/:id/reviews')
  product(@Param('id', new UuidPipe('Product')) id: string, @Query() q: ReviewsQuery) {
    return this.reviewsService.productReviews(id, q);
  }
}

/** The shop's reviews and its one answer to each. */
@Controller('seller/reviews')
@Roles('seller')
export class SellerReviewsController {
  constructor(private readonly reviewsService: ReviewsService) {}

  @Get()
  list(@CurrentUser() user: AuthUser, @Query() q: SellerReviewsQuery) {
    return this.reviewsService.sellerReviews(user, q);
  }

  @Post(':id/reply')
  @HttpCode(HttpStatus.OK)
  @RateLimit({ name: 'review-reply', limit: 60, windowMs: 3600_000 })
  reply(@CurrentUser() user: AuthUser, @Param('id', new UuidPipe('Review')) id: string, @Body() dto: ReplyDto): Promise<ShopReviewView> {
    return this.reviewsService.reply(user, id, dto);
  }
}
