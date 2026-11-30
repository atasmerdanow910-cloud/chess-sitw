import { HttpStatus, Inject, Injectable } from '@nestjs/common';
import { Type } from 'class-transformer';
import { IsBoolean, IsInt, IsNumber, IsOptional, IsString, Length, Matches, Max, Min, ValidateIf } from 'class-validator';
import { asc, eq, sql } from 'drizzle-orm';
import { AuditService } from '../audit/audit.service';
import { ApiError, errors } from '../common/api-error';
import { PRINTABLE, Trim } from '../common/validation';
import { DB, Db } from '../db/db.module';
import { PlanRow, plans, platformSettings, SettingsRow, ShopRow } from '../db/schema';

const DAY_MS = 24 * 3600 * 1000;

/**
 * Grace days as SQL, for catalog queries: a shop stays visible this long after its paid period
 * (owner's decision of day 7: 3 days). Read from the settings row in the same query.
 */
export const graceDaysSql = sql`coalesce((SELECT grace_days FROM platform_settings LIMIT 1), 3)`;

export interface SettingsView {
  graceDays: number;
  reminderDays: number;
  trialDays: number;
  /** Manat. */
  founderPrice: number;
  founderMonths: number;
  founderSlots: number;
}

export interface PlanView {
  id: string;
  nameRu: string;
  nameTk: string;
  /** Manat a month. */
  price: number;
  /** Null: no limit. */
  productLimit: number | null;
  priority: boolean;
  isActive: boolean;
}

/** Where a shop stands with paying: drives the seller's banner, the owner's filters and reminders. */
export type SubscriptionState = 'pending' | 'blocked' | 'paid' | 'ending' | 'grace' | 'expired';

export interface SubscriptionView {
  state: SubscriptionState;
  paidUntil: string | null;
  /** While paid: days left; in grace: days until the shop is hidden. */
  daysLeft: number | null;
  /** The end of the grace period (the shop is hidden from then on). */
  hiddenFrom: string | null;
}

export function subscriptionOf(shop: Pick<ShopRow, 'status' | 'subscriptionUntil'>, s: Pick<SettingsRow, 'graceDays' | 'reminderDays'>, now = new Date()): SubscriptionView {
  const until = shop.subscriptionUntil;
  const hiddenFrom = until ? new Date(until.getTime() + s.graceDays * DAY_MS) : null;
  const base = { paidUntil: until?.toISOString() ?? null, hiddenFrom: hiddenFrom?.toISOString() ?? null };
  if (shop.status === 'pending') return { state: 'pending', daysLeft: null, ...base };
  if (shop.status === 'blocked') return { state: 'blocked', daysLeft: null, ...base };
  if (!until || !hiddenFrom) return { state: 'expired', daysLeft: null, ...base };
  const days = (to: Date) => Math.max(0, Math.ceil((to.getTime() - now.getTime()) / DAY_MS));
  if (until > now) return { state: days(until) <= s.reminderDays ? 'ending' : 'paid', daysLeft: days(until), ...base };
  if (hiddenFrom > now) return { state: 'grace', daysLeft: days(hiddenFrom), ...base };
  return { state: 'expired', daysLeft: 0, ...base };
}

/** Calendar months, keeping the day when possible (31 Jan + 1 month = 28/29 Feb). */
export function addMonths(date: Date, months: number): Date {
  const d = new Date(date.getTime());
  const day = d.getUTCDate();
  d.setUTCDate(1);
  d.setUTCMonth(d.getUTCMonth() + months);
  const last = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate();
  d.setUTCDate(Math.min(day, last));
  return d;
}

export class UpdateSettingsDto {
  @IsOptional() @IsInt() @Min(0) @Max(30) graceDays?: number;
  @IsOptional() @IsInt() @Min(1) @Max(30) reminderDays?: number;
  @IsOptional() @IsInt() @Min(0) @Max(365) trialDays?: number;
  @IsOptional() @IsNumber({ maxDecimalPlaces: 2 }) @Min(0) @Max(1_000_000) founderPrice?: number;
  @IsOptional() @IsInt() @Min(0) @Max(24) founderMonths?: number;
  @IsOptional() @IsInt() @Min(0) @Max(1000) founderSlots?: number;
}

export class UpdatePlanDto {
  @IsOptional() @Trim() @IsString() @Length(1, 40) @Matches(PRINTABLE) nameRu?: string;
  @IsOptional() @Trim() @IsString() @Length(1, 40) @Matches(PRINTABLE) nameTk?: string;
  @IsOptional() @IsNumber({ maxDecimalPlaces: 2 }) @Min(0) @Max(1_000_000) price?: number;

  /** Null removes the limit. */
  @IsOptional()
  @ValidateIf((_o, v) => v !== null)
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(100_000)
  productLimit?: number | null;

  @IsOptional() @IsBoolean() priority?: boolean;
  @IsOptional() @IsBoolean() isActive?: boolean;
}

const settingsView = (s: SettingsRow): SettingsView => ({
  graceDays: s.graceDays,
  reminderDays: s.reminderDays,
  trialDays: s.trialDays,
  founderPrice: s.founderPriceTenge / 100,
  founderMonths: s.founderMonths,
  founderSlots: s.founderSlots,
});

export const planView = (p: PlanRow): PlanView => ({
  id: p.id,
  nameRu: p.nameRu,
  nameTk: p.nameTk,
  price: p.priceTenge / 100,
  productLimit: p.productLimit,
  priority: p.priority,
  isActive: p.isActive,
});

/**
 * Settings and tariffs of the platform, kept in the database (spec, section 9: prices not in the
 * code). Settings are read often (visibility, reminders) and change rarely: kept for 30 seconds.
 */
@Injectable()
export class PlatformService {
  private cached: { value: SettingsRow; at: number } | null = null;

  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly audit: AuditService,
  ) {}

  async settingsRow(): Promise<SettingsRow> {
    if (this.cached && Date.now() - this.cached.at < 30_000) return this.cached.value;
    const [row] = await this.db.select().from(platformSettings).limit(1);
    const value = row ?? (await this.db.insert(platformSettings).values({}).onConflictDoNothing().returning())[0] ?? (await this.db.select().from(platformSettings).limit(1))[0];
    this.cached = { value, at: Date.now() };
    return value;
  }

  async settings(): Promise<SettingsView> {
    return settingsView(await this.settingsRow());
  }

  async updateSettings(ownerId: string, dto: UpdateSettingsDto): Promise<SettingsView> {
    await this.settingsRow();
    const [row] = await this.db
      .update(platformSettings)
      .set({
        ...(dto.graceDays !== undefined && { graceDays: dto.graceDays }),
        ...(dto.reminderDays !== undefined && { reminderDays: dto.reminderDays }),
        ...(dto.trialDays !== undefined && { trialDays: dto.trialDays }),
        ...(dto.founderPrice !== undefined && { founderPriceTenge: Math.round(dto.founderPrice * 100) }),
        ...(dto.founderMonths !== undefined && { founderMonths: dto.founderMonths }),
        ...(dto.founderSlots !== undefined && { founderSlots: dto.founderSlots }),
        updatedAt: new Date(),
        updatedBy: ownerId,
      })
      .where(eq(platformSettings.id, true))
      .returning();
    this.cached = { value: row, at: Date.now() };
    await this.audit.log(ownerId, 'settings.update', 'settings', 'platform', { ...dto });
    return settingsView(row);
  }

  async plans(includeInactive: boolean): Promise<PlanView[]> {
    const rows = await this.db.select().from(plans).orderBy(asc(plans.sort), asc(plans.id));
    return rows.filter((p) => includeInactive || p.isActive).map(planView);
  }

  async plan(id: string): Promise<PlanRow> {
    const [row] = await this.db.select().from(plans).where(eq(plans.id, id)).limit(1);
    if (!row) throw errors.notFound('Plan');
    return row;
  }

  async updatePlan(ownerId: string, id: string, dto: UpdatePlanDto): Promise<PlanView> {
    await this.plan(id);
    if (id === 'trial' && dto.isActive === false) {
      throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'The trial plan can not be switched off', { fields: ['isActive'] });
    }
    const [row] = await this.db
      .update(plans)
      .set({
        ...(dto.nameRu !== undefined && { nameRu: dto.nameRu }),
        ...(dto.nameTk !== undefined && { nameTk: dto.nameTk }),
        ...(dto.price !== undefined && { priceTenge: Math.round(dto.price * 100) }),
        ...(dto.productLimit !== undefined && { productLimit: dto.productLimit }),
        ...(dto.priority !== undefined && { priority: dto.priority }),
        ...(dto.isActive !== undefined && { isActive: dto.isActive }),
      })
      .where(eq(plans.id, id))
      .returning();
    await this.audit.log(ownerId, 'plan.update', 'plan', id, { ...dto });
    return planView(row);
  }
}
