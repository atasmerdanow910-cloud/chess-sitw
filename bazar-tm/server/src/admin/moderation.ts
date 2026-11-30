import { Body, Controller, Get, HttpCode, HttpStatus, Inject, Injectable, Param, Post, Query } from '@nestjs/common';
import { Type } from 'class-transformer';
import { IsIn, IsInt, IsOptional, IsString, Length, Matches, Max, MaxLength, Min } from 'class-validator';
import { and, asc, count, desc, eq, inArray, isNotNull, ne } from 'drizzle-orm';
import { AuditService } from '../audit/audit.service';
import { ChatService } from '../chat/chat.service';
import type { MessageView } from '../chat/chat.service';
import { ApiError, errors } from '../common/api-error';
import { AuthUser, CurrentUser, Roles } from '../common/auth-user';
import { UuidPipe } from '../common/uuid.pipe';
import { MULTILINE, Trim } from '../common/validation';
import { DB, Db } from '../db/db.module';
import { conversations, messages, productMedia, products, reports, shops, users } from '../db/schema';
import { MediaService } from '../media/media.service';
import { pushTexts, PushService } from '../push/push.service';
import { ReviewsService } from '../reviews/reviews';
import { AdminShopsService } from './admin-shops';
import { AdminUsersService } from './admin-users.controller';

export const REPORT_ACTIONS = ['dismiss', 'hide_product', 'hide_review', 'block_shop', 'block_user'] as const;
export type ReportAction = (typeof REPORT_ACTIONS)[number];

const RESOLUTION: Record<ReportAction, 'dismissed' | 'product_hidden' | 'review_hidden' | 'shop_blocked' | 'user_blocked'> = {
  dismiss: 'dismissed',
  hide_product: 'product_hidden',
  hide_review: 'review_hidden',
  block_shop: 'shop_blocked',
  block_user: 'user_blocked',
};

export class ReportsQuery {
  /** Open complaints waiting for a decision, or the ones already decided. */
  @IsOptional()
  @IsIn(['open', 'closed'])
  status: 'open' | 'closed' = 'open';

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(100)
  limit = 30;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(10_000)
  offset = 0;
}

export class ResolveReportDto {
  @IsIn(REPORT_ACTIONS)
  action!: ReportAction;

  /** The owner's note; for a hidden product it is the reason the seller sees. */
  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(300)
  @Matches(MULTILINE)
  note?: string;
}

export class HideProductDto {
  /** Shown to the seller: why the product was hidden. */
  @Trim()
  @IsString()
  @Length(1, 300)
  @Matches(MULTILINE)
  reason!: string;
}

type ReportRow = typeof reports.$inferSelect;
type Person = { id: string; name: string; role: string; isBlocked: boolean };

/** What a complaint is about, with the people and things the owner may act on. */
export interface ReportTarget {
  /** False when the thing no longer exists (a deleted product, for example). */
  exists: boolean;
  shop: { id: string; name: string; status: string } | null;
  product: { id: string; title: string; photoUrl: string | null; hidden: boolean } | null;
  /** The person the complaint is against: the sender of the message, the other side of the chat, the shop's seller. */
  user: Person | null;
  /** For complaints about chats: the buyer of the conversation. */
  buyer: { id: string; name: string } | null;
  conversationId: string | null;
  /** For complaints about a review: the review itself (it is public anyway). */
  review: { id: string; rating: number; text: string; hidden: boolean } | null;
}

export interface ReportView {
  id: string;
  targetType: string;
  targetId: string;
  reason: string;
  note: string;
  status: string;
  resolution: string | null;
  ownerNote: string;
  reporter: { id: string; name: string } | null;
  target: ReportTarget;
  /** Open complaints about the same thing from different people (this one included). */
  sameTarget: number;
  /** What the owner can do about it now. */
  actions: ReportAction[];
  createdAt: string;
  resolvedAt: string | null;
}

export interface ReportDetail extends ReportView {
  /** For a chat complaint: the reported message and up to 20 around it (never the whole chat). */
  chat: { conversationId: string; focusSeq: number | null; messages: MessageView[] } | null;
}

export interface HiddenProductView {
  id: string;
  title: string;
  photoUrl: string | null;
  shop: { id: string; name: string };
  reason: string;
  hiddenAt: string;
}

/**
 * Complaints (spec, section 4: "модерация жалоб, скрытие товаров"). The owner sees what was
 * reported and decides: dismiss, hide the product, block the shop or the person. One decision
 * answers every open complaint about the same thing. Opening a chat complaint is written to the
 * audit log: the owner reads private messages only there, and only a short piece.
 */
@Injectable()
export class ModerationService {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly chat: ChatService,
    private readonly shopsAdmin: AdminShopsService,
    private readonly usersAdmin: AdminUsersService,
    private readonly media: MediaService,
    private readonly push: PushService,
    private readonly audit: AuditService,
    private readonly reviews: ReviewsService,
  ) {}

  async list(q: ReportsQuery): Promise<{ items: ReportView[]; total: number; open: number }> {
    const where = q.status === 'open' ? eq(reports.status, 'open') : ne(reports.status, 'open');
    const rows = await this.db
      .select()
      .from(reports)
      .where(where)
      .orderBy(q.status === 'open' ? asc(reports.createdAt) : desc(reports.resolvedAt))
      .limit(q.limit)
      .offset(q.offset);
    const [{ total }] = await this.db.select({ total: count() }).from(reports).where(where);
    const [{ open }] = await this.db.select({ open: count() }).from(reports).where(eq(reports.status, 'open'));
    const items: ReportView[] = [];
    for (const row of rows) items.push(await this.view(row));
    return { items, total, open };
  }

  async detail(owner: AuthUser, id: string): Promise<ReportDetail> {
    const row = await this.row(id);
    const view = await this.view(row);
    let chat: ReportDetail['chat'] = null;
    const conversationId = view.target.conversationId;
    if (conversationId && (row.targetType === 'message' || row.targetType === 'conversation')) {
      const piece = await this.chat.excerpt(conversationId, row.targetType === 'message' ? row.targetId : null, row.createdAt);
      chat = { conversationId, ...piece };
      await this.audit.log(owner.id, 'report.view_chat', 'report', id, { conversationId, messages: piece.messages.length });
    }
    return { ...view, chat };
  }

  async resolve(owner: AuthUser, id: string, dto: ResolveReportDto): Promise<ReportView> {
    const row = await this.row(id);
    if (row.status !== 'open') throw new ApiError('report_closed', HttpStatus.CONFLICT, 'This complaint is already decided');
    const view = await this.view(row);
    if (!view.actions.includes(dto.action)) {
      throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'This decision does not fit the complaint', { fields: ['action'] });
    }
    const target = view.target;
    switch (dto.action) {
      case 'hide_product':
        await this.hide(owner, target.product!.id, dto.note || row.reason);
        break;
      case 'hide_review':
        await this.reviews.hide(target.review!.id, dto.note || row.reason);
        await this.audit.log(owner.id, 'review.hide', 'review', target.review!.id, { reason: dto.note || row.reason });
        break;
      case 'block_shop':
        await this.shopsAdmin.update(owner, target.shop!.id, { status: 'blocked' });
        break;
      case 'block_user':
        await this.usersAdmin.block(owner.id, target.user!.id);
        break;
      case 'dismiss':
        break;
    }
    // One decision answers everyone who complained about the same thing.
    await this.db
      .update(reports)
      .set({
        status: dto.action === 'dismiss' ? 'dismissed' : 'resolved',
        resolution: RESOLUTION[dto.action],
        ownerNote: dto.note ?? '',
        resolvedAt: new Date(),
        resolvedBy: owner.id,
      })
      .where(and(eq(reports.targetType, row.targetType), eq(reports.targetId, row.targetId), eq(reports.status, 'open')));
    await this.audit.log(owner.id, 'report.resolve', 'report', id, { action: dto.action, targetType: row.targetType, targetId: row.targetId });
    return this.view(await this.row(id));
  }

  // ---- products hidden by the owner ----------------------------------------------------------------

  async hiddenProducts(): Promise<{ items: HiddenProductView[] }> {
    const rows = await this.db
      .select({
        id: products.id,
        title: products.title,
        reason: products.moderationReason,
        hiddenAt: products.moderationHiddenAt,
        shopId: shops.id,
        shopName: shops.name,
      })
      .from(products)
      .innerJoin(shops, eq(shops.id, products.shopId))
      .where(and(isNotNull(products.moderationHiddenAt), ne(products.status, 'deleted')))
      .orderBy(desc(products.moderationHiddenAt))
      .limit(200);
    const photos = await this.photos(rows.map((r) => r.id));
    return {
      items: rows.map((r) => ({
        id: r.id,
        title: r.title,
        photoUrl: photos.get(r.id) ?? null,
        shop: { id: r.shopId, name: r.shopName },
        reason: r.reason ?? '',
        hiddenAt: r.hiddenAt!.toISOString(),
      })),
    };
  }

  /** Hides a product from buyers; the seller sees it with the reason and can't show it again. */
  async hide(owner: AuthUser, productId: string, reason: string): Promise<void> {
    const [row] = await this.db
      .update(products)
      .set({ moderationHiddenAt: new Date(), moderationReason: reason.slice(0, 300), updatedAt: new Date() })
      .where(and(eq(products.id, productId), ne(products.status, 'deleted')))
      .returning({ id: products.id, shopId: products.shopId });
    if (!row) throw errors.notFound('Product');
    await this.audit.log(owner.id, 'product.hide', 'product', productId, { reason });
    const [shop] = await this.db.select({ ownerUserId: shops.ownerUserId }).from(shops).where(eq(shops.id, row.shopId)).limit(1);
    this.push.notify(shop?.ownerUserId, (lang) => pushTexts.productHidden(lang), { type: 'seller' }, `moderation:${productId}`);
  }

  async unhide(owner: AuthUser, productId: string): Promise<void> {
    const [row] = await this.db
      .update(products)
      .set({ moderationHiddenAt: null, moderationReason: null, updatedAt: new Date() })
      .where(and(eq(products.id, productId), isNotNull(products.moderationHiddenAt)))
      .returning({ id: products.id });
    if (!row) throw errors.notFound('Product');
    await this.audit.log(owner.id, 'product.unhide', 'product', productId);
  }

  // ---- inside ------------------------------------------------------------------------------------

  private async row(id: string): Promise<ReportRow> {
    const [row] = await this.db.select().from(reports).where(eq(reports.id, id)).limit(1);
    if (!row) throw errors.notFound('Report');
    return row;
  }

  private async view(r: ReportRow): Promise<ReportView> {
    const target = await this.describe(r);
    const reporter = r.reporterId ? await this.person(r.reporterId) : null;
    const [{ same }] = await this.db
      .select({ same: count() })
      .from(reports)
      .where(and(eq(reports.targetType, r.targetType), eq(reports.targetId, r.targetId), eq(reports.status, 'open')));
    return {
      id: r.id,
      targetType: r.targetType,
      targetId: r.targetId,
      reason: r.reason,
      note: r.note,
      status: r.status,
      resolution: r.resolution,
      ownerNote: r.ownerNote,
      reporter: reporter && { id: reporter.id, name: reporter.name },
      target,
      sameTarget: same,
      actions: r.status === 'open' ? this.actions(target, r.targetType) : [],
      createdAt: r.createdAt.toISOString(),
      resolvedAt: r.resolvedAt?.toISOString() ?? null,
    };
  }

  private actions(t: ReportTarget, type: string): ReportAction[] {
    const list: ReportAction[] = ['dismiss'];
    if (t.exists && t.product && !t.product.hidden) list.push('hide_product');
    if (t.review && !t.review.hidden) list.push('hide_review');
    // A review is the buyer's: its shop is shown for context, not as the one to blame.
    if (t.shop && t.shop.status !== 'blocked' && type !== 'review') list.push('block_shop');
    if (t.user && t.user.role !== 'owner' && !t.user.isBlocked) list.push('block_user');
    return list;
  }

  private async describe(r: ReportRow): Promise<ReportTarget> {
    const empty: ReportTarget = { exists: false, shop: null, product: null, user: null, buyer: null, conversationId: null, review: null };
    switch (r.targetType) {
      case 'product': {
        const [p] = await this.db
          .select({ id: products.id, title: products.title, status: products.status, hiddenAt: products.moderationHiddenAt, shopId: products.shopId })
          .from(products)
          .where(eq(products.id, r.targetId))
          .limit(1);
        if (!p) return empty;
        const shop = await this.shop(p.shopId);
        const photo = (await this.photos([p.id])).get(p.id) ?? null;
        return {
          ...empty,
          exists: p.status !== 'deleted',
          shop: shop && { id: shop.id, name: shop.name, status: shop.status },
          product: { id: p.id, title: p.title, photoUrl: photo, hidden: p.hiddenAt !== null },
          user: shop?.ownerUserId ? await this.person(shop.ownerUserId) : null,
        };
      }
      case 'shop': {
        const shop = await this.shop(r.targetId);
        if (!shop) return empty;
        return {
          ...empty,
          exists: true,
          shop: { id: shop.id, name: shop.name, status: shop.status },
          user: shop.ownerUserId ? await this.person(shop.ownerUserId) : null,
        };
      }
      case 'message':
      case 'conversation': {
        let conversationId = r.targetId;
        let against: string | null = null;
        if (r.targetType === 'message') {
          const [m] = await this.db
            .select({ conversationId: messages.conversationId, senderId: messages.senderId })
            .from(messages)
            .where(eq(messages.id, r.targetId))
            .limit(1);
          if (!m) return empty;
          conversationId = m.conversationId;
          against = m.senderId;
        }
        const [conv] = await this.db
          .select({ id: conversations.id, buyerId: conversations.buyerId, shopId: conversations.shopId })
          .from(conversations)
          .where(eq(conversations.id, conversationId))
          .limit(1);
        if (!conv) return empty;
        const shop = await this.shop(conv.shopId);
        // A complaint about a whole conversation is against the other side of it.
        if (r.targetType === 'conversation') against = r.reporterId === conv.buyerId ? (shop?.ownerUserId ?? null) : conv.buyerId;
        const buyer = await this.person(conv.buyerId);
        return {
          ...empty,
          exists: true,
          conversationId: conv.id,
          shop: shop && { id: shop.id, name: shop.name, status: shop.status },
          user: against ? await this.person(against) : null,
          buyer: buyer && { id: buyer.id, name: buyer.name },
        };
      }
      case 'user': {
        const user = await this.person(r.targetId);
        return { ...empty, exists: user !== null, user };
      }
      case 'review': {
        const review = await this.reviews.row(r.targetId);
        if (!review) return empty;
        const shop = await this.shop(review.shopId);
        return {
          ...empty,
          exists: true,
          shop: shop && { id: shop.id, name: shop.name, status: shop.status },
          user: review.buyerId ? await this.person(review.buyerId) : null,
          review: { id: review.id, rating: review.rating, text: review.text, hidden: review.hiddenAt !== null },
        };
      }
      default:
        return empty;
    }
  }

  private async shop(id: string) {
    const [row] = await this.db
      .select({ id: shops.id, name: shops.name, status: shops.status, ownerUserId: shops.ownerUserId })
      .from(shops)
      .where(eq(shops.id, id))
      .limit(1);
    return row ?? null;
  }

  private async person(id: string): Promise<Person | null> {
    const [row] = await this.db
      .select({ id: users.id, name: users.name, role: users.role, isBlocked: users.isBlocked })
      .from(users)
      .where(eq(users.id, id))
      .limit(1);
    return row ?? null;
  }

  private async photos(ids: string[]): Promise<Map<string, string | null>> {
    if (ids.length === 0) return new Map();
    const rows = await this.db
      .selectDistinctOn([productMedia.productId], { productId: productMedia.productId, thumbPath: productMedia.thumbPath })
      .from(productMedia)
      .where(inArray(productMedia.productId, ids))
      .orderBy(productMedia.productId, asc(productMedia.sort));
    return new Map(rows.map((r) => [r.productId, this.media.url(r.thumbPath)]));
  }
}

@Controller('admin')
@Roles('owner')
export class ModerationController {
  constructor(private readonly service: ModerationService) {}

  @Get('reports')
  list(@Query() q: ReportsQuery) {
    return this.service.list(q);
  }

  @Get('reports/:id')
  detail(@CurrentUser() owner: AuthUser, @Param('id', new UuidPipe('Report')) id: string) {
    return this.service.detail(owner, id);
  }

  @Post('reports/:id/resolve')
  @HttpCode(HttpStatus.OK)
  resolve(@CurrentUser() owner: AuthUser, @Param('id', new UuidPipe('Report')) id: string, @Body() dto: ResolveReportDto) {
    return this.service.resolve(owner, id, dto);
  }

  @Get('products/hidden')
  hidden() {
    return this.service.hiddenProducts();
  }

  @Post('products/:id/hide')
  @HttpCode(HttpStatus.OK)
  async hide(@CurrentUser() owner: AuthUser, @Param('id', new UuidPipe('Product')) id: string, @Body() dto: HideProductDto): Promise<{ ok: true }> {
    await this.service.hide(owner, id, dto.reason);
    return { ok: true };
  }

  @Post('products/:id/unhide')
  @HttpCode(HttpStatus.OK)
  async unhide(@CurrentUser() owner: AuthUser, @Param('id', new UuidPipe('Product')) id: string): Promise<{ ok: true }> {
    await this.service.unhide(owner, id);
    return { ok: true };
  }
}
