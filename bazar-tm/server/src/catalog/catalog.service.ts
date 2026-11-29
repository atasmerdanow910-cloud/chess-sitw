import { Inject, Injectable } from '@nestjs/common';
import { and, asc, count, desc, eq, gt, gte, inArray, like, lte, SQL, sql } from 'drizzle-orm';
import { errors } from '../common/api-error';
import { RATE_LIMIT_STORE, RateLimitStore } from '../common/rate-limit';
import { likeContains, searchKey } from '../common/search';
import { CONFIG } from '../config/config.module';
import { AppConfig } from '../config/env';
import { DB, Db } from '../db/db.module';
import { categories, productMedia, products, productVariants, shops } from '../db/schema';
import { MediaService } from '../media/media.service';
import { toTenge } from '../products/products.service';
import { CatalogProductsQuery, CatalogShopsQuery, ProductSort } from './catalog.dto';

export interface PhotoRef {
  url: string;
  thumbUrl: string;
  width: number;
  height: number;
}

export interface ShopRef {
  id: string;
  name: string;
  logoUrl: string | null;
}

/** A product tile in a list: one small photo, no description (lists stay light on slow internet). */
export interface ProductCard {
  id: string;
  title: string;
  categoryId: string;
  /** Manat with up to 2 decimals. */
  price: number;
  stock: number;
  views: number;
  createdAt: string;
  photo: PhotoRef | null;
  shop: ShopRef;
}

/** The product page: every photo, variants, description and where the shop is. */
export interface ProductDetail extends Omit<ProductCard, 'photo' | 'shop'> {
  description: string;
  colors: string[];
  sizes: string[];
  photos: Array<PhotoRef & { id: string }>;
  shop: ShopRef & { address: string | null; hours: string | null };
}

export interface ShopCard {
  id: string;
  name: string;
  logoUrl: string | null;
  address: string | null;
  productCount: number;
}

/** The shop page. The phone is not here: only signed-in users get it, from /contact. */
export interface ShopDetail extends ShopCard {
  description: string | null;
  hours: string | null;
  legalName: string | null;
  returnPolicy: string | null;
  hasPhone: boolean;
  createdAt: string;
}

export interface CategoryView {
  id: string;
  parentId: string | null;
  nameRu: string;
  nameTk: string;
  icon: string;
}

/** One page of a list. [total] is counted only for the first page (it costs an extra query). */
export interface Page<T> {
  items: T[];
  hasMore: boolean;
  total?: number;
}

export interface HomeView {
  categories: CategoryView[];
  newProducts: ProductCard[];
  popularShops: ShopCard[];
}

const HOUR_MS = 3_600_000;

/**
 * What buyers may see (spec, section 4): a shop is in the catalog while it is active and its
 * subscription or free month is paid; a product, while it is active and its shop is visible.
 * Hidden, blocked and unpaid data is never deleted — it just stops being shown.
 */
export const shopVisible: SQL = and(eq(shops.status, 'active'), gt(shops.subscriptionUntil, sql`now()`))!;
export const productVisible: SQL = and(eq(products.status, 'active'), shopVisible)!;

/** Columns of a product tile, from products joined with shops. */
export const cardColumns = {
  id: products.id,
  title: products.title,
  categoryId: products.categoryId,
  priceTenge: products.priceTenge,
  stock: products.stock,
  views: products.views,
  createdAt: products.createdAt,
  shopId: shops.id,
  shopName: shops.name,
  shopLogo: shops.logo,
};

type CardRow = {
  id: string;
  title: string;
  categoryId: string;
  priceTenge: number;
  stock: number;
  views: number;
  createdAt: Date;
  shopId: string;
  shopName: string;
  shopLogo: string | null;
};

@Injectable()
export class CatalogService {
  private home$: Promise<HomeView> | null = null;
  private homeAt = 0;
  private homeValue: HomeView | null = null;
  /** The home page is the most opened screen: a short cache keeps it off the database. */
  private readonly homeCacheMs: number;

  constructor(
    @Inject(DB) private readonly db: Db,
    @Inject(CONFIG) config: AppConfig,
    @Inject(RATE_LIMIT_STORE) private readonly store: RateLimitStore,
    private readonly media: MediaService,
  ) {
    this.homeCacheMs = config.nodeEnv === 'test' ? 0 : 30_000;
  }

  async categories(): Promise<CategoryView[]> {
    return this.db
      .select({ id: categories.id, parentId: categories.parentId, nameRu: categories.nameRu, nameTk: categories.nameTk, icon: categories.icon })
      .from(categories)
      .where(eq(categories.isActive, true))
      .orderBy(asc(categories.sort), asc(categories.id));
  }

  /** Categories, newest products and popular shops in one answer: one round trip on a slow network. */
  async home(): Promise<HomeView> {
    if (this.homeValue && Date.now() - this.homeAt < this.homeCacheMs) return this.homeValue;
    // Many phones opening the app at once share one database trip instead of each making their own.
    this.home$ ??= (async () => {
      const [cats, fresh, popular] = await Promise.all([
        this.categories(),
        this.products(Object.assign(new CatalogProductsQuery(), { sort: 'new', limit: 12 })),
        this.shops(Object.assign(new CatalogShopsQuery(), { sort: 'popular', limit: 8 }), true),
      ]);
      const value = { categories: cats, newProducts: fresh.items, popularShops: popular.items };
      this.homeValue = value;
      this.homeAt = Date.now();
      return value;
    })().finally(() => (this.home$ = null));
    return this.home$;
  }

  async products(q: CatalogProductsQuery): Promise<Page<ProductCard>> {
    const where: SQL[] = [productVisible];
    const text = q.search ? searchKey(q.search) : '';
    if (text) where.push(like(products.searchKey, likeContains(text)));
    if (q.categoryId) where.push(eq(products.categoryId, q.categoryId));
    if (q.shopId) where.push(eq(products.shopId, q.shopId));
    if (q.priceMin !== undefined) where.push(gte(products.priceTenge, toTenge(q.priceMin)));
    if (q.priceMax !== undefined) where.push(lte(products.priceTenge, toTenge(q.priceMax)));
    const condition = and(...where);

    const rows = await this.db
      .select(cardColumns)
      .from(products)
      .innerJoin(shops, eq(shops.id, products.shopId))
      .where(condition)
      .orderBy(...this.order(q.sort))
      .limit(q.limit + 1)
      .offset(q.offset);
    const hasMore = rows.length > q.limit;
    const items = await this.cards(rows.slice(0, q.limit));
    if (q.offset > 0) return { items, hasMore };
    const total = hasMore
      ? (await this.db.select({ n: count() }).from(products).innerJoin(shops, eq(shops.id, products.shopId)).where(condition))[0].n
      : items.length;
    return { items, hasMore, total };
  }

  async product(id: string): Promise<ProductDetail> {
    const [row] = await this.db
      .select({ ...cardColumns, description: products.description, shopAddress: shops.address, shopHours: shops.hours })
      .from(products)
      .innerJoin(shops, eq(shops.id, products.shopId))
      .where(and(eq(products.id, id), productVisible))
      .limit(1);
    if (!row) throw errors.notFound('Product');
    const [variants, media] = await Promise.all([
      this.db.select().from(productVariants).where(eq(productVariants.productId, id)).orderBy(asc(productVariants.sort)),
      this.db.select().from(productMedia).where(eq(productMedia.productId, id)).orderBy(asc(productMedia.sort), asc(productMedia.createdAt)),
    ]);
    return {
      ...this.base(row),
      description: row.description,
      colors: variants.filter((v) => v.name === 'color').map((v) => v.value),
      sizes: variants.filter((v) => v.name === 'size').map((v) => v.value),
      photos: media.map((m) => ({ id: m.id, ...this.photo(m) })),
      shop: { ...this.shopRef(row), address: row.shopAddress, hours: row.shopHours },
    };
  }

  /**
   * Counts a product view at most once per hour per address: refreshing the page or opening it
   * again and again does not inflate the number the seller sees. Nothing about the viewer is
   * stored in the database, the hourly marks live only in the rate-limit store.
   */
  async countView(productId: string, viewer: string): Promise<void> {
    try {
      if ((await this.store.hit(`view:${productId}:${viewer}`, HOUR_MS)) !== 1) return;
      await this.db
        .update(products)
        .set({ views: sql`${products.views} + 1` })
        .where(eq(products.id, productId));
    } catch {
      // A lost view is not worth failing the product page.
    }
  }

  async shops(q: CatalogShopsQuery, withProductsOnly = false): Promise<Page<ShopCard>> {
    const where: SQL[] = [shopVisible];
    const text = q.search ? searchKey(q.search) : '';
    if (text) where.push(like(shops.searchKey, likeContains(text)));
    const condition = and(...where);
    const productCount = sql<number>`count(${products.id}) FILTER (WHERE ${products.status} = 'active')`.mapWith(Number);
    const views = sql<number>`coalesce(sum(${products.views}) FILTER (WHERE ${products.status} = 'active'), 0)`.mapWith(Number);

    let query = this.db
      .select({ id: shops.id, name: shops.name, logo: shops.logo, address: shops.address, productCount })
      .from(shops)
      .leftJoin(products, eq(products.shopId, shops.id))
      .where(condition)
      .groupBy(shops.id)
      .$dynamic();
    // On the home page a shop without products would be an empty promise: show only shops with goods.
    if (withProductsOnly) query = query.having(sql`count(${products.id}) FILTER (WHERE ${products.status} = 'active') > 0`);
    const rows = await query
      .orderBy(...(q.sort === 'new' ? [desc(shops.createdAt), desc(shops.id)] : [desc(views), desc(shops.createdAt), desc(shops.id)]))
      .limit(q.limit + 1)
      .offset(q.offset);
    const hasMore = rows.length > q.limit;
    const items = rows.slice(0, q.limit).map((r) => ({
      id: r.id,
      name: r.name,
      logoUrl: this.media.url(r.logo),
      address: r.address,
      productCount: r.productCount,
    }));
    if (q.offset > 0 || withProductsOnly) return { items, hasMore };
    const total = hasMore ? (await this.db.select({ n: count() }).from(shops).where(condition))[0].n : items.length;
    return { items, hasMore, total };
  }

  async shop(id: string): Promise<ShopDetail> {
    const [row] = await this.db.select().from(shops).where(and(eq(shops.id, id), shopVisible)).limit(1);
    if (!row) throw errors.notFound('Shop');
    const [{ n }] = await this.db
      .select({ n: count() })
      .from(products)
      .where(and(eq(products.shopId, id), eq(products.status, 'active')));
    return {
      id: row.id,
      name: row.name,
      logoUrl: this.media.url(row.logo),
      address: row.address,
      productCount: n,
      description: row.description,
      hours: row.hours,
      legalName: row.legalName,
      returnPolicy: row.returnPolicy,
      hasPhone: Boolean(row.phone),
      createdAt: row.createdAt.toISOString(),
    };
  }

  /** The shop's phone, for signed-in users only (collecting numbers needs an account and is limited). */
  async contact(id: string): Promise<{ phone: string | null }> {
    const [row] = await this.db.select({ phone: shops.phone }).from(shops).where(and(eq(shops.id, id), shopVisible)).limit(1);
    if (!row) throw errors.notFound('Shop');
    return { phone: row.phone };
  }

  /** Throws "not found" unless the product is in the catalog right now. */
  async ensureVisible(productId: string): Promise<void> {
    const [row] = await this.db
      .select({ id: products.id })
      .from(products)
      .innerJoin(shops, eq(shops.id, products.shopId))
      .where(and(eq(products.id, productId), productVisible))
      .limit(1);
    if (!row) throw errors.notFound('Product');
  }

  /** Product tiles with their first photo (one query for all photos of the page). */
  async cards(rows: CardRow[]): Promise<ProductCard[]> {
    if (rows.length === 0) return [];
    const photos = await this.db
      .selectDistinctOn([productMedia.productId], {
        productId: productMedia.productId,
        path: productMedia.path,
        thumbPath: productMedia.thumbPath,
        width: productMedia.width,
        height: productMedia.height,
      })
      .from(productMedia)
      .where(
        inArray(
          productMedia.productId,
          rows.map((r) => r.id),
        ),
      )
      .orderBy(productMedia.productId, asc(productMedia.sort), asc(productMedia.createdAt));
    const first = new Map(photos.map((p) => [p.productId, p]));
    return rows.map((r) => this.card(r, first.get(r.id)));
  }

  private card(r: CardRow, photo: { path: string; thumbPath: string; width: number; height: number } | undefined): ProductCard {
    return { ...this.base(r), photo: photo ? this.photo(photo) : null, shop: this.shopRef(r) };
  }

  private base(r: CardRow): Omit<ProductCard, 'photo' | 'shop'> {
    return {
      id: r.id,
      title: r.title,
      categoryId: r.categoryId,
      price: r.priceTenge / 100,
      stock: r.stock,
      views: r.views,
      createdAt: r.createdAt.toISOString(),
    };
  }

  private shopRef(r: CardRow): ShopRef {
    return { id: r.shopId, name: r.shopName, logoUrl: this.media.url(r.shopLogo) };
  }

  private photo(m: { path: string; thumbPath: string; width: number; height: number }): PhotoRef {
    return { url: this.media.url(m.path)!, thumbUrl: this.media.url(m.thumbPath)!, width: m.width, height: m.height };
  }

  /** In-stock products always come first; within each group, the chosen order. */
  private order(sort: ProductSort): SQL[] {
    const inStockFirst = sql`(${products.stock} = 0)`;
    switch (sort) {
      case 'cheap':
        return [inStockFirst, asc(products.priceTenge), asc(products.id)];
      case 'expensive':
        return [inStockFirst, desc(products.priceTenge), desc(products.id)];
      case 'new':
        return [inStockFirst, desc(products.createdAt), desc(products.id)];
      case 'popular':
        return [inStockFirst, desc(products.views), desc(products.createdAt), desc(products.id)];
    }
  }
}
