import { Inject, Injectable } from '@nestjs/common';
import { sql } from 'drizzle-orm';
import { ratingOf, RatingView } from '../catalog/catalog.service';
import { DB, Db } from '../db/db.module';
import { ShopRow } from '../db/schema';
import { MediaService } from '../media/media.service';

/** Days are counted in Turkmenistan time, like the owner's figures. */
const TZ = 'Asia/Ashgabat';

export interface TopProduct {
  id: string;
  title: string;
  photoUrl: string | null;
  /** Views for the most viewed, pieces sold for the most ordered. */
  value: number;
}

/** The seller's figures (spec, section 4: views, orders, popular products). */
export interface SellerStatsView {
  views: number;
  products: { total: number; visible: number; outOfStock: number };
  orders: { new: number; confirmed: number; shipping: number; delivered: number; cancelled: number; total: number };
  /** Manat of handed-over orders: this month (Ashgabat time) and all time. */
  revenue: { month: number; total: number };
  /** The last 14 days, oldest first: orders made that day and their sum (cancelled ones not counted in the sum). */
  ordersByDay: Array<{ day: string; orders: number; amount: number }>;
  topViewed: TopProduct[];
  /** By pieces in orders that were not cancelled, the last 90 days. */
  topOrdered: TopProduct[];
  rating: RatingView;
}

type Row = Record<string, unknown>;
const num = (v: unknown) => Number(v ?? 0);

@Injectable()
export class SellerStatsService {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly media: MediaService,
  ) {}

  async forShop(shop: ShopRow): Promise<SellerStatsView> {
    const id = shop.id;
    const one = async (query: ReturnType<typeof sql>): Promise<Row> => ((await this.db.execute(query)).rows[0] ?? {}) as Row;
    const many = async (query: ReturnType<typeof sql>): Promise<Row[]> => (await this.db.execute(query)).rows as Row[];
    const monthStart = sql`(date_trunc('month', now() AT TIME ZONE ${TZ}) AT TIME ZONE ${TZ})`;
    const firstPhoto = sql`(SELECT pm.thumb_path FROM product_media pm WHERE pm.product_id = p.id ORDER BY pm.sort, pm.created_at LIMIT 1)`;

    const [products, orders, byDay, viewed, ordered] = await Promise.all([
      one(sql`
        SELECT count(*) AS total,
          count(*) FILTER (WHERE status = 'active' AND moderation_hidden_at IS NULL) AS visible,
          count(*) FILTER (WHERE stock = 0) AS out_of_stock,
          coalesce(sum(views), 0) AS views
        FROM products WHERE shop_id = ${id} AND status <> 'deleted'`),
      one(sql`
        SELECT count(*) AS total,
          count(*) FILTER (WHERE status = 'new') AS new,
          count(*) FILTER (WHERE status = 'confirmed') AS confirmed,
          count(*) FILTER (WHERE status = 'shipping') AS shipping,
          count(*) FILTER (WHERE status = 'delivered') AS delivered,
          count(*) FILTER (WHERE status = 'cancelled') AS cancelled,
          coalesce(sum(total_tenge) FILTER (WHERE status = 'delivered'), 0) AS revenue,
          coalesce(sum(total_tenge) FILTER (WHERE status = 'delivered' AND updated_at >= ${monthStart}), 0) AS revenue_month
        FROM orders WHERE shop_id = ${id}`),
      many(sql`
        WITH days AS (
          SELECT generate_series((now() AT TIME ZONE ${TZ})::date - 13, (now() AT TIME ZONE ${TZ})::date, interval '1 day')::date AS d
        ), o AS (
          SELECT (created_at AT TIME ZONE ${TZ})::date AS d, count(*) AS n,
            coalesce(sum(total_tenge) FILTER (WHERE status <> 'cancelled'), 0) AS amount
          FROM orders WHERE shop_id = ${id} AND created_at >= now() - interval '15 days' GROUP BY 1
        )
        SELECT to_char(days.d, 'YYYY-MM-DD') AS day, coalesce(o.n, 0) AS orders, coalesce(o.amount, 0) AS amount
        FROM days LEFT JOIN o ON o.d = days.d ORDER BY days.d`),
      many(sql`
        SELECT p.id, p.title, p.views AS value, ${firstPhoto} AS photo
        FROM products p WHERE p.shop_id = ${id} AND p.status <> 'deleted' AND p.views > 0
        ORDER BY p.views DESC, p.created_at DESC LIMIT 5`),
      many(sql`
        SELECT p.id, p.title, sum(oi.qty) AS value, ${firstPhoto} AS photo
        FROM order_items oi
        JOIN orders o ON o.id = oi.order_id
        JOIN products p ON p.id = oi.product_id
        WHERE o.shop_id = ${id} AND o.status <> 'cancelled' AND o.created_at >= now() - interval '90 days' AND p.status <> 'deleted'
        GROUP BY p.id, p.title
        ORDER BY value DESC, p.title LIMIT 5`),
    ]);

    const top = (rows: Row[]): TopProduct[] =>
      rows.map((r) => ({ id: String(r.id), title: String(r.title), photoUrl: this.media.url((r.photo as string | null) ?? null), value: num(r.value) }));
    return {
      views: num(products.views),
      products: { total: num(products.total), visible: num(products.visible), outOfStock: num(products.out_of_stock) },
      orders: {
        new: num(orders.new),
        confirmed: num(orders.confirmed),
        shipping: num(orders.shipping),
        delivered: num(orders.delivered),
        cancelled: num(orders.cancelled),
        total: num(orders.total),
      },
      revenue: { month: num(orders.revenue_month) / 100, total: num(orders.revenue) / 100 },
      ordersByDay: byDay.map((r) => ({ day: String(r.day), orders: num(r.orders), amount: num(r.amount) / 100 })),
      topViewed: top(viewed),
      topOrdered: top(ordered),
      rating: ratingOf(shop.ratingSum, shop.ratingCount),
    };
  }
}
