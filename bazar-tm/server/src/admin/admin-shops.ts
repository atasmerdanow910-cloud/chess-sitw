import { Body, Controller, Delete, Get, HttpStatus, Inject, Injectable, Param, Patch, Post, Query } from '@nestjs/common';
import { Type } from 'class-transformer';
import { IsBoolean, IsIn, IsInt, IsNumber, IsOptional, IsString, Matches, Max, MaxLength, Min } from 'class-validator';
import { and, count, desc, eq, gt, ilike, isNull, lte, ne, or, SQL, sql } from 'drizzle-orm';
import { AuditService } from '../audit/audit.service';
import { ApiError, errors } from '../common/api-error';
import { AuthUser, CurrentUser, Roles } from '../common/auth-user';
import { UuidPipe } from '../common/uuid.pipe';
import { MULTILINE, Trim } from '../common/validation';
import { DB, Db } from '../db/db.module';
import { PaymentRow, plans, products, ShopRow, shops, subscriptionPayments, users } from '../db/schema';
import { ratingOf, RatingView } from '../catalog/catalog.service';
import { MediaService } from '../media/media.service';
import { addMonths, graceDaysSql, PlanView, planView, PlatformService, subscriptionOf, SubscriptionState, SubscriptionView } from './platform.service';

export const SHOP_FILTERS = ['paid', 'ending', 'grace', 'expired', 'blocked', 'pending'] as const;

export class AdminShopsQuery {
  @IsOptional()
  @IsString()
  @MaxLength(60)
  search?: string;

  @IsOptional()
  @IsIn(SHOP_FILTERS)
  state?: (typeof SHOP_FILTERS)[number];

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

/** A payment the owner received (cash or transfer) for some months of a plan. */
export class PaymentDto {
  @IsString()
  @Matches(/^[a-z][a-z0-9_]{1,30}$/)
  planId!: string;

  @IsInt()
  @Min(1)
  @Max(24)
  months!: number;

  /** Manat actually received. */
  @IsNumber({ maxDecimalPlaces: 2 })
  @Min(0)
  @Max(10_000_000)
  amount!: number;

  @IsIn(['cash', 'transfer'])
  method!: 'cash' | 'transfer';

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(300)
  @Matches(MULTILINE)
  note?: string;
}

export class UpdateShopByOwnerDto {
  @IsOptional()
  @IsIn(['active', 'blocked'])
  status?: 'active' | 'blocked';

  /** Changes the plan without a payment (for example, a present for a good trader). */
  @IsOptional()
  @IsString()
  @Matches(/^[a-z][a-z0-9_]{1,30}$/)
  planId?: string;

  @IsOptional()
  @IsBoolean()
  founder?: boolean;

  /** "Verified trader" (decision 4a of day 8: the owner sets it by hand). */
  @IsOptional()
  @IsBoolean()
  verified?: boolean;
}

export interface AdminShopView {
  id: string;
  name: string;
  logoUrl: string | null;
  owner: { id: string; name: string; phone: string | null } | null;
  status: ShopRow['status'];
  plan: PlanView;
  founder: boolean;
  verified: boolean;
  subscription: SubscriptionView;
  productCount: number;
  rating: RatingView;
  /** The shop's link and QR code: /s/<code>. */
  code: string;
  createdAt: string;
}

export interface PaymentView {
  id: string;
  planId: string;
  months: number;
  amount: number;
  method: 'cash' | 'transfer';
  note: string;
  paidFrom: string;
  paidUntil: string;
  cancelled: boolean;
  createdAt: string;
}

const paymentView = (p: PaymentRow): PaymentView => ({
  id: p.id,
  planId: p.planId,
  months: p.months,
  amount: p.amountTenge / 100,
  method: p.method,
  note: p.note,
  paidFrom: p.paidFrom.toISOString(),
  paidUntil: p.paidUntil.toISOString(),
  cancelled: p.cancelledAt !== null,
  createdAt: p.createdAt.toISOString(),
});

const likePattern = (text: string) => `%${text.replace(/[\\%_]/g, (c) => `\\${c}`)}%`;
type Tx = Parameters<Parameters<Db['transaction']>[0]>[0];

/**
 * The owner's side of subscriptions (spec, section 4): every shop with its paying state, payments
 * received in cash or by transfer, cancelling a mistaken payment, blocking, the "founder" price.
 * Every change goes to the audit log with the owner's id.
 */
@Injectable()
export class AdminShopsService {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly platform: PlatformService,
    private readonly audit: AuditService,
    private readonly media: MediaService,
  ) {}

  async list(q: AdminShopsQuery): Promise<{ items: AdminShopView[]; total: number; founders: number }> {
    const settings = await this.platform.settingsRow();
    const conditions: SQL[] = [];
    const search = q.search?.trim();
    if (search) {
      const digits = search.replace(/\D/g, '');
      const byName = or(ilike(shops.name, likePattern(search)), ilike(users.name, likePattern(search)))!;
      conditions.push(digits.length >= 3 ? or(byName, ilike(users.phone, likePattern(digits)))! : byName);
    }
    const graceEnd = sql`${shops.subscriptionUntil} + make_interval(days => ${graceDaysSql})`;
    const remindFrom = sql`now() + make_interval(days => ${settings.reminderDays})`;
    const active = eq(shops.status, 'active');
    switch (q.state) {
      case 'pending':
      case 'blocked':
        conditions.push(eq(shops.status, q.state));
        break;
      case 'paid':
        conditions.push(active, gt(shops.subscriptionUntil, remindFrom));
        break;
      case 'ending':
        conditions.push(active, gt(shops.subscriptionUntil, sql`now()`), lte(shops.subscriptionUntil, remindFrom));
        break;
      case 'grace':
        conditions.push(active, lte(shops.subscriptionUntil, sql`now()`), gt(graceEnd, sql`now()`));
        break;
      case 'expired':
        conditions.push(active, or(isNull(shops.subscriptionUntil), lte(graceEnd, sql`now()`))!);
        break;
    }
    const where = conditions.length ? and(...conditions) : undefined;
    const productCount = sql<number>`(select count(*) from ${products} where ${products.shopId} = ${shops.id} and ${products.status} <> 'deleted')`.mapWith(Number);
    const rows = await this.db
      .select({ shop: shops, plan: plans, ownerName: users.name, ownerPhone: users.phone, productCount })
      .from(shops)
      .innerJoin(plans, eq(plans.id, shops.planId))
      .leftJoin(users, eq(users.id, shops.ownerUserId))
      .where(where)
      .orderBy(sql`${shops.subscriptionUntil} asc nulls first`, desc(shops.createdAt))
      .limit(q.limit)
      .offset(q.offset);
    const [{ total }] = await this.db
      .select({ total: count() })
      .from(shops)
      .leftJoin(users, eq(users.id, shops.ownerUserId))
      .where(where);
    const [{ founders }] = await this.db.select({ founders: count() }).from(shops).where(eq(shops.founder, true));
    return {
      items: rows.map((r) => this.view(r.shop, r.plan, r.ownerName, r.ownerPhone, r.productCount, settings)),
      total,
      founders,
    };
  }

  async detail(id: string): Promise<AdminShopView & { payments: PaymentView[] }> {
    const settings = await this.platform.settingsRow();
    const [row] = await this.db
      .select({ shop: shops, plan: plans, ownerName: users.name, ownerPhone: users.phone })
      .from(shops)
      .innerJoin(plans, eq(plans.id, shops.planId))
      .leftJoin(users, eq(users.id, shops.ownerUserId))
      .where(eq(shops.id, id))
      .limit(1);
    if (!row) throw errors.notFound('Shop');
    const [{ n }] = await this.db
      .select({ n: count() })
      .from(products)
      .where(and(eq(products.shopId, id), ne(products.status, 'deleted')));
    const payments = await this.db
      .select()
      .from(subscriptionPayments)
      .where(eq(subscriptionPayments.shopId, id))
      .orderBy(desc(subscriptionPayments.createdAt))
      .limit(50);
    return { ...this.view(row.shop, row.plan, row.ownerName, row.ownerPhone, n, settings), payments: payments.map(paymentView) };
  }

  /**
   * Records a payment: the paid period grows by [months] from its current end (or from today when
   * it already ended), and the shop moves to the paid plan. Reminders start again for the new end.
   */
  async pay(owner: AuthUser, shopId: string, dto: PaymentDto) {
    const plan = await this.platform.plan(dto.planId);
    if (!plan.isActive) throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'This plan is switched off', { fields: ['planId'] });
    const payment = await this.db.transaction(async (tx) => {
      const shop = await this.lock(tx, shopId);
      const now = new Date();
      const from = shop.subscriptionUntil && shop.subscriptionUntil > now ? shop.subscriptionUntil : now;
      const until = addMonths(from, dto.months);
      const [row] = await tx
        .insert(subscriptionPayments)
        .values({
          shopId,
          planId: plan.id,
          months: dto.months,
          amountTenge: Math.round(dto.amount * 100),
          method: dto.method,
          note: dto.note ?? '',
          paidFrom: from,
          paidUntil: until,
          previousUntil: shop.subscriptionUntil,
          previousPlanId: shop.planId,
          createdBy: owner.id,
        })
        .returning();
      await tx.update(shops).set({ subscriptionUntil: until, planId: plan.id, remindedAt: null, updatedAt: now }).where(eq(shops.id, shopId));
      return row;
    });
    await this.audit.log(owner.id, 'shop.payment', 'shop', shopId, {
      paymentId: payment.id,
      planId: plan.id,
      months: dto.months,
      amount: dto.amount,
      method: dto.method,
    });
    return this.detail(shopId);
  }

  /** A mistaken payment: only the latest one can be cancelled; the paid period goes back to before it. */
  async cancelPayment(owner: AuthUser, shopId: string, paymentId: string) {
    await this.db.transaction(async (tx) => {
      const shop = await this.lock(tx, shopId);
      const [latest] = await tx
        .select()
        .from(subscriptionPayments)
        .where(and(eq(subscriptionPayments.shopId, shopId), isNull(subscriptionPayments.cancelledAt)))
        .orderBy(desc(subscriptionPayments.createdAt))
        .limit(1);
      if (!latest) throw errors.notFound('Payment');
      if (latest.id !== paymentId) {
        throw new ApiError('payment_not_latest', HttpStatus.CONFLICT, 'Only the latest payment of a shop can be cancelled');
      }
      await tx.update(subscriptionPayments).set({ cancelledAt: new Date(), cancelledBy: owner.id }).where(eq(subscriptionPayments.id, paymentId));
      await tx
        .update(shops)
        .set({ subscriptionUntil: latest.previousUntil, planId: latest.previousPlanId ?? shop.planId, updatedAt: new Date() })
        .where(eq(shops.id, shopId));
    });
    await this.audit.log(owner.id, 'shop.payment_cancel', 'shop', shopId, { paymentId });
    return this.detail(shopId);
  }

  async update(owner: AuthUser, shopId: string, dto: UpdateShopByOwnerDto) {
    const settings = await this.platform.settingsRow();
    if (dto.planId !== undefined) await this.platform.plan(dto.planId);
    await this.db.transaction(async (tx) => {
      const shop = await this.lock(tx, shopId);
      if (dto.founder === true && !shop.founder) {
        // Founders' places are limited (decision of day 7: the first 20–30 traders).
        await tx.execute(sql`select pg_advisory_xact_lock(hashtext('bazar-founders'))`);
        const [{ n }] = await tx.select({ n: count() }).from(shops).where(eq(shops.founder, true));
        if (n >= settings.founderSlots) {
          throw new ApiError('founder_slots_full', HttpStatus.CONFLICT, `All ${settings.founderSlots} founder places are taken`);
        }
      }
      const status = dto.status === undefined ? undefined : dto.status === 'blocked' ? ('blocked' as const) : shop.ownerUserId ? ('active' as const) : ('pending' as const);
      await tx
        .update(shops)
        .set({
          ...(status !== undefined && { status }),
          ...(dto.planId !== undefined && { planId: dto.planId }),
          ...(dto.founder !== undefined && { founder: dto.founder }),
          ...(dto.verified !== undefined && { verified: dto.verified }),
          updatedAt: new Date(),
        })
        .where(eq(shops.id, shopId));
    });
    if (dto.status === 'blocked') await this.audit.log(owner.id, 'shop.block', 'shop', shopId);
    if (dto.status === 'active') await this.audit.log(owner.id, 'shop.unblock', 'shop', shopId);
    if (dto.planId !== undefined) await this.audit.log(owner.id, 'shop.plan', 'shop', shopId, { planId: dto.planId });
    if (dto.founder !== undefined) await this.audit.log(owner.id, 'shop.founder', 'shop', shopId, { founder: dto.founder });
    if (dto.verified !== undefined) await this.audit.log(owner.id, 'shop.verified', 'shop', shopId, { verified: dto.verified });
    return this.detail(shopId);
  }

  private async lock(tx: Tx, id: string): Promise<ShopRow> {
    const [shop] = await tx.select().from(shops).where(eq(shops.id, id)).for('update');
    if (!shop) throw errors.notFound('Shop');
    return shop;
  }

  private view(
    shop: ShopRow,
    plan: typeof plans.$inferSelect,
    ownerName: string | null,
    ownerPhone: string | null,
    productCount: number,
    settings: Awaited<ReturnType<PlatformService['settingsRow']>>,
  ): AdminShopView {
    return {
      id: shop.id,
      name: shop.name,
      logoUrl: this.media.url(shop.logo),
      owner: shop.ownerUserId ? { id: shop.ownerUserId, name: ownerName ?? '', phone: ownerPhone } : null,
      status: shop.status,
      plan: planView(plan),
      founder: shop.founder,
      verified: shop.verified,
      subscription: subscriptionOf(shop, settings),
      productCount,
      rating: ratingOf(shop.ratingSum, shop.ratingCount),
      code: shop.publicCode,
      createdAt: shop.createdAt.toISOString(),
    };
  }
}

@Controller('admin/shops')
@Roles('owner')
export class AdminShopsController {
  constructor(private readonly service: AdminShopsService) {}

  @Get()
  list(@Query() q: AdminShopsQuery) {
    return this.service.list(q);
  }

  @Get(':id')
  detail(@Param('id', new UuidPipe('Shop')) id: string) {
    return this.service.detail(id);
  }

  @Patch(':id')
  update(@CurrentUser() owner: AuthUser, @Param('id', new UuidPipe('Shop')) id: string, @Body() dto: UpdateShopByOwnerDto) {
    return this.service.update(owner, id, dto);
  }

  @Post(':id/payments')
  pay(@CurrentUser() owner: AuthUser, @Param('id', new UuidPipe('Shop')) id: string, @Body() dto: PaymentDto) {
    return this.service.pay(owner, id, dto);
  }

  @Delete(':id/payments/:paymentId')
  cancel(@CurrentUser() owner: AuthUser, @Param('id', new UuidPipe('Shop')) id: string, @Param('paymentId', new UuidPipe('Payment')) paymentId: string) {
    return this.service.cancelPayment(owner, id, paymentId);
  }
}

export type { SubscriptionState };
