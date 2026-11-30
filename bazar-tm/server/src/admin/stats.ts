import { Controller, Get, Inject, Injectable } from '@nestjs/common';
import { sql } from 'drizzle-orm';
import { Roles } from '../common/auth-user';
import { DB, Db } from '../db/db.module';
import { PlatformService } from './platform.service';

/** Days and months are counted in Turkmenistan time: "today" starts at midnight in Ashgabat. */
const TZ = 'Asia/Ashgabat';

export interface StatsView {
  users: { total: number; buyers: number; sellers: number; newToday: number; newWeek: number; blocked: number };
  shops: { total: number; paid: number; ending: number; grace: number; expired: number; blocked: number; pending: number; founders: number };
  products: { visible: number; hiddenByOwner: number };
  orders: { today: number; week: number; month: number; deliveredMonth: number; deliveredMonthAmount: number };
  /** The last 14 days, oldest first: orders made that day and their total (cancelled ones not counted in the total). */
  ordersByDay: Array<{ day: string; orders: number; amount: number }>;
  /** Subscription money received (payments not cancelled), the last 6 months, oldest first. */
  revenueByMonth: Array<{ month: string; amount: number; payments: number }>;
  revenue: { thisMonth: number; lastMonth: number; total: number };
  reports: { open: number };
}

type Row = Record<string, unknown>;
const num = (v: unknown) => Number(v ?? 0);

/** Platform figures for the owner (spec, section 4: users, shops, orders, subscription income). */
@Injectable()
export class StatsService {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly platform: PlatformService,
  ) {}

  async overview(): Promise<StatsView> {
    const s = await this.platform.settingsRow();
    const one = async (query: ReturnType<typeof sql>): Promise<Row> => ((await this.db.execute(query)).rows[0] ?? {}) as Row;
    const many = async (query: ReturnType<typeof sql>): Promise<Row[]> => (await this.db.execute(query)).rows as Row[];
    const todayStart = sql`(date_trunc('day', now() AT TIME ZONE ${TZ}) AT TIME ZONE ${TZ})`;
    const monthStart = sql`(date_trunc('month', now() AT TIME ZONE ${TZ}) AT TIME ZONE ${TZ})`;

    const [users, shops, products, orders, byDay, byMonth, revenue, reports] = await Promise.all([
      one(sql`
        SELECT count(*) AS total,
          count(*) FILTER (WHERE role = 'buyer') AS buyers,
          count(*) FILTER (WHERE role = 'seller') AS sellers,
          count(*) FILTER (WHERE created_at >= ${todayStart}) AS new_today,
          count(*) FILTER (WHERE created_at >= now() - interval '7 days') AS new_week,
          count(*) FILTER (WHERE is_blocked) AS blocked
        FROM users`),
      one(sql`
        SELECT count(*) AS total,
          count(*) FILTER (WHERE status = 'pending') AS pending,
          count(*) FILTER (WHERE status = 'blocked') AS blocked,
          count(*) FILTER (WHERE status = 'active' AND subscription_until > now() + make_interval(days => ${s.reminderDays})) AS paid,
          count(*) FILTER (WHERE status = 'active' AND subscription_until > now() AND subscription_until <= now() + make_interval(days => ${s.reminderDays})) AS ending,
          count(*) FILTER (WHERE status = 'active' AND subscription_until <= now() AND subscription_until + make_interval(days => ${s.graceDays}) > now()) AS grace,
          count(*) FILTER (WHERE status = 'active' AND (subscription_until IS NULL OR subscription_until + make_interval(days => ${s.graceDays}) <= now())) AS expired,
          count(*) FILTER (WHERE founder) AS founders
        FROM shops`),
      one(sql`
        SELECT count(*) FILTER (WHERE status = 'active' AND moderation_hidden_at IS NULL) AS visible,
          count(*) FILTER (WHERE status <> 'deleted' AND moderation_hidden_at IS NOT NULL) AS hidden
        FROM products`),
      one(sql`
        SELECT count(*) FILTER (WHERE created_at >= ${todayStart}) AS today,
          count(*) FILTER (WHERE created_at >= now() - interval '7 days') AS week,
          count(*) FILTER (WHERE created_at >= ${monthStart}) AS month,
          count(*) FILTER (WHERE created_at >= ${monthStart} AND status = 'delivered') AS delivered,
          coalesce(sum(total_tenge) FILTER (WHERE created_at >= ${monthStart} AND status = 'delivered'), 0) AS delivered_amount
        FROM orders WHERE created_at >= now() - interval '40 days'`),
      many(sql`
        WITH days AS (
          SELECT generate_series((now() AT TIME ZONE ${TZ})::date - 13, (now() AT TIME ZONE ${TZ})::date, interval '1 day')::date AS d
        ), o AS (
          SELECT (created_at AT TIME ZONE ${TZ})::date AS d, count(*) AS n,
            coalesce(sum(total_tenge) FILTER (WHERE status <> 'cancelled'), 0) AS amount
          FROM orders WHERE created_at >= now() - interval '15 days' GROUP BY 1
        )
        SELECT to_char(days.d, 'YYYY-MM-DD') AS day, coalesce(o.n, 0) AS orders, coalesce(o.amount, 0) AS amount
        FROM days LEFT JOIN o ON o.d = days.d ORDER BY days.d`),
      many(sql`
        WITH months AS (
          SELECT generate_series(date_trunc('month', now() AT TIME ZONE ${TZ}) - interval '5 months', date_trunc('month', now() AT TIME ZONE ${TZ}), interval '1 month') AS m
        ), p AS (
          SELECT date_trunc('month', created_at AT TIME ZONE ${TZ}) AS m, sum(amount_tenge) AS amount, count(*) AS n
          FROM subscription_payments WHERE cancelled_at IS NULL AND created_at >= now() - interval '7 months' GROUP BY 1
        )
        SELECT to_char(months.m, 'YYYY-MM') AS month, coalesce(p.amount, 0) AS amount, coalesce(p.n, 0) AS payments
        FROM months LEFT JOIN p ON p.m = months.m ORDER BY months.m`),
      one(sql`
        SELECT coalesce(sum(amount_tenge) FILTER (WHERE created_at >= ${monthStart}), 0) AS this_month,
          coalesce(sum(amount_tenge) FILTER (WHERE created_at >= ${monthStart} - interval '1 month' AND created_at < ${monthStart}), 0) AS last_month,
          coalesce(sum(amount_tenge), 0) AS total
        FROM subscription_payments WHERE cancelled_at IS NULL`),
      one(sql`SELECT count(*) AS open FROM reports WHERE status = 'open'`),
    ]);

    const manat = (v: unknown) => num(v) / 100;
    return {
      users: {
        total: num(users.total),
        buyers: num(users.buyers),
        sellers: num(users.sellers),
        newToday: num(users.new_today),
        newWeek: num(users.new_week),
        blocked: num(users.blocked),
      },
      shops: {
        total: num(shops.total),
        paid: num(shops.paid),
        ending: num(shops.ending),
        grace: num(shops.grace),
        expired: num(shops.expired),
        blocked: num(shops.blocked),
        pending: num(shops.pending),
        founders: num(shops.founders),
      },
      products: { visible: num(products.visible), hiddenByOwner: num(products.hidden) },
      orders: {
        today: num(orders.today),
        week: num(orders.week),
        month: num(orders.month),
        deliveredMonth: num(orders.delivered),
        deliveredMonthAmount: manat(orders.delivered_amount),
      },
      ordersByDay: byDay.map((r) => ({ day: String(r.day), orders: num(r.orders), amount: manat(r.amount) })),
      revenueByMonth: byMonth.map((r) => ({ month: String(r.month), amount: manat(r.amount), payments: num(r.payments) })),
      revenue: { thisMonth: manat(revenue.this_month), lastMonth: manat(revenue.last_month), total: manat(revenue.total) },
      reports: { open: num(reports.open) },
    };
  }
}

@Controller('admin/stats')
@Roles('owner')
export class StatsController {
  constructor(private readonly stats: StatsService) {}

  @Get()
  overview(): Promise<StatsView> {
    return this.stats.overview();
  }
}
