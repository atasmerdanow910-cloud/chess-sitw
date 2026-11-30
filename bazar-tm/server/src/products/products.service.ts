import { HttpStatus, Inject, Injectable } from '@nestjs/common';
import { and, asc, count, desc, eq, inArray, like, ne, SQL, sql } from 'drizzle-orm';
import { ApiError, errors } from '../common/api-error';
import { likeContains, searchKey } from '../common/search';
import { DB, Db } from '../db/db.module';
import { categories, plans, ProductRow, productMedia, products, productVariants, ShopRow, shops } from '../db/schema';
import { MediaService } from '../media/media.service';
import { UsersService } from '../users/users.service';
import { CreateProductDto, ListProductsQuery, UpdateProductDto } from './products.dto';

export const MAX_PHOTOS = 10;

export interface PhotoView {
  id: string;
  url: string;
  thumbUrl: string;
  width: number;
  height: number;
}

export interface ProductView {
  id: string;
  title: string;
  description: string;
  categoryId: string;
  /** Manat with up to 2 decimals. */
  price: number;
  stock: number;
  visible: boolean;
  colors: string[];
  sizes: string[];
  photos: PhotoView[];
  views: number;
  /** Hidden by the platform owner after a complaint: not shown to buyers whatever the seller sets. */
  moderation: { reason: string } | null;
  createdAt: string;
  updatedAt: string;
}

export const toTenge = (manat: number) => Math.round(manat * 100);

/**
 * Products of the signed-in seller's shop. The shop always comes from the account, never from the
 * request, and every product query is limited to that shop: another shop's product is simply "not found".
 */
@Injectable()
export class ProductsService {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly media: MediaService,
    private readonly users: UsersService,
  ) {}

  async shopFor(userId: string, forWrite = false): Promise<ShopRow> {
    const shop = await this.users.shopOf(userId);
    if (!shop) throw errors.notFound('Shop');
    if (forWrite && shop.status !== 'active') throw new ApiError('shop_blocked', HttpStatus.FORBIDDEN, 'The shop is not active');
    return shop;
  }

  async list(shopId: string, query: ListProductsQuery): Promise<{ items: ProductView[]; total: number }> {
    const conditions: SQL[] = [eq(products.shopId, shopId), ne(products.status, 'deleted')];
    if (query.status) conditions.push(eq(products.status, query.status));
    const search = query.search?.trim();
    if (search) conditions.push(like(products.searchKey, likeContains(searchKey(search))));
    const where = and(...conditions);
    const rows = await this.db.select().from(products).where(where).orderBy(desc(products.createdAt)).limit(query.limit).offset(query.offset);
    const [{ total }] = await this.db.select({ total: count() }).from(products).where(where);
    return { items: await this.views(rows), total };
  }

  async get(shopId: string, id: string): Promise<ProductView> {
    return (await this.views([await this.own(shopId, id)]))[0];
  }

  async create(shopId: string, dto: CreateProductDto): Promise<ProductView> {
    await this.ensureCategory(dto.categoryId);
    const id = await this.db.transaction(async (tx) => {
      // The plan's limit (spec, section 9). The shop row is locked: two uploads at once can't both
      // take the last free place.
      const [shop] = await tx
        .select({ limit: plans.productLimit, planId: plans.id })
        .from(shops)
        .innerJoin(plans, eq(plans.id, shops.planId))
        .where(eq(shops.id, shopId))
        .for('update', { of: shops });
      if (shop?.limit != null) {
        const [{ n }] = await tx
          .select({ n: count() })
          .from(products)
          .where(and(eq(products.shopId, shopId), ne(products.status, 'deleted')));
        if (n >= shop.limit) {
          throw new ApiError('plan_limit', HttpStatus.FORBIDDEN, `The plan allows ${shop.limit} products`, { limit: shop.limit, planId: shop.planId });
        }
      }
      const [row] = await tx
        .insert(products)
        .values({
          shopId,
          categoryId: dto.categoryId,
          title: dto.title,
          searchKey: searchKey(dto.title),
          description: dto.description ?? '',
          priceTenge: toTenge(dto.price),
          stock: dto.stock,
        })
        .returning({ id: products.id });
      await this.writeVariants(tx, row.id, 'color', dto.colors);
      await this.writeVariants(tx, row.id, 'size', dto.sizes);
      return row.id;
    });
    return this.get(shopId, id);
  }

  async update(shopId: string, id: string, dto: UpdateProductDto): Promise<ProductView> {
    const current = await this.own(shopId, id);
    if (dto.visible === true && current.moderationHiddenAt) {
      throw new ApiError('product_moderated', HttpStatus.FORBIDDEN, 'The platform owner hid this product');
    }
    if (dto.categoryId) await this.ensureCategory(dto.categoryId);
    await this.db.transaction(async (tx) => {
      await tx
        .update(products)
        .set({
          ...(dto.title !== undefined && { title: dto.title, searchKey: searchKey(dto.title) }),
          ...(dto.description !== undefined && { description: dto.description }),
          ...(dto.categoryId !== undefined && { categoryId: dto.categoryId }),
          ...(dto.price !== undefined && { priceTenge: toTenge(dto.price) }),
          ...(dto.stock !== undefined && { stock: dto.stock }),
          ...(dto.visible !== undefined && { status: dto.visible ? ('active' as const) : ('hidden' as const) }),
          updatedAt: new Date(),
        })
        .where(and(eq(products.id, id), eq(products.shopId, shopId)));
      if (dto.colors !== undefined) await this.writeVariants(tx, id, 'color', dto.colors, true);
      if (dto.sizes !== undefined) await this.writeVariants(tx, id, 'size', dto.sizes, true);
    });
    return this.get(shopId, id);
  }

  /** Hidden from everyone but kept, so past orders still show what was bought. */
  async remove(shopId: string, id: string): Promise<void> {
    await this.own(shopId, id);
    await this.db
      .update(products)
      .set({ status: 'deleted', updatedAt: new Date() })
      .where(and(eq(products.id, id), eq(products.shopId, shopId)));
  }

  async addPhoto(shopId: string, id: string, data: Buffer): Promise<ProductView> {
    await this.own(shopId, id);
    if ((await this.photoCount(id)) >= MAX_PHOTOS) throw this.tooManyPhotos();
    const saved = await this.media.saveProductPhoto(shopId, data);
    const added = await this.db.transaction(async (tx) => {
      // Lock the product so two uploads at once can't both take the last free place.
      await tx.select({ id: products.id }).from(products).where(eq(products.id, id)).for('update');
      const [{ n, last }] = await tx
        .select({ n: count(), last: sql<number>`coalesce(max(${productMedia.sort}), -1)` })
        .from(productMedia)
        .where(eq(productMedia.productId, id));
      if (n >= MAX_PHOTOS) return false;
      await tx.insert(productMedia).values({ productId: id, ...saved, sort: Number(last) + 1 });
      return true;
    });
    if (!added) {
      await this.media.remove(saved.path, saved.thumbPath);
      throw this.tooManyPhotos();
    }
    return this.get(shopId, id);
  }

  async removePhoto(shopId: string, id: string, photoId: string): Promise<ProductView> {
    await this.own(shopId, id);
    const [row] = await this.db
      .delete(productMedia)
      .where(and(eq(productMedia.id, photoId), eq(productMedia.productId, id)))
      .returning({ path: productMedia.path, thumbPath: productMedia.thumbPath });
    if (!row) throw errors.notFound('Photo');
    await this.media.remove(row.path, row.thumbPath);
    return this.get(shopId, id);
  }

  /** The first photo is the one shown in the catalog. */
  async orderPhotos(shopId: string, id: string, ids: string[]): Promise<ProductView> {
    await this.own(shopId, id);
    const current = await this.db.select({ id: productMedia.id }).from(productMedia).where(eq(productMedia.productId, id));
    const known = new Set(current.map((r) => r.id));
    if (ids.length !== known.size || ids.some((x) => !known.has(x))) {
      throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'List every photo of the product exactly once', { fields: ['ids'] });
    }
    await this.db.transaction(async (tx) => {
      for (const [index, photoId] of ids.entries()) {
        await tx.update(productMedia).set({ sort: index }).where(and(eq(productMedia.id, photoId), eq(productMedia.productId, id)));
      }
    });
    return this.get(shopId, id);
  }

  async countInShop(shopId: string): Promise<number> {
    const [{ n }] = await this.db
      .select({ n: count() })
      .from(products)
      .where(and(eq(products.shopId, shopId), ne(products.status, 'deleted')));
    return n;
  }

  private async own(shopId: string, id: string): Promise<ProductRow> {
    const [row] = await this.db
      .select()
      .from(products)
      .where(and(eq(products.id, id), eq(products.shopId, shopId), ne(products.status, 'deleted')))
      .limit(1);
    if (!row) throw errors.notFound('Product');
    return row;
  }

  private async ensureCategory(id: string): Promise<void> {
    const [row] = await this.db
      .select({ id: categories.id })
      .from(categories)
      .where(and(eq(categories.id, id), eq(categories.isActive, true)))
      .limit(1);
    if (!row) throw new ApiError('unknown_category', HttpStatus.BAD_REQUEST, 'No such category', { fields: ['categoryId'] });
  }

  private async photoCount(id: string): Promise<number> {
    const [{ n }] = await this.db.select({ n: count() }).from(productMedia).where(eq(productMedia.productId, id));
    return n;
  }

  private tooManyPhotos(): ApiError {
    return new ApiError('too_many_photos', HttpStatus.BAD_REQUEST, `At most ${MAX_PHOTOS} photos per product`);
  }

  private async writeVariants(tx: Parameters<Parameters<Db['transaction']>[0]>[0], productId: string, name: 'color' | 'size', values?: string[], replace = false): Promise<void> {
    if (replace) await tx.delete(productVariants).where(and(eq(productVariants.productId, productId), eq(productVariants.name, name)));
    if (!values?.length) return;
    await tx.insert(productVariants).values(values.map((value, sort) => ({ productId, name, value, sort })));
  }

  private async views(rows: ProductRow[]): Promise<ProductView[]> {
    if (rows.length === 0) return [];
    const ids = rows.map((r) => r.id);
    const variants = await this.db.select().from(productVariants).where(inArray(productVariants.productId, ids)).orderBy(asc(productVariants.sort));
    const media = await this.db
      .select()
      .from(productMedia)
      .where(inArray(productMedia.productId, ids))
      .orderBy(asc(productMedia.sort), asc(productMedia.createdAt));
    return rows.map((r) => ({
      id: r.id,
      title: r.title,
      description: r.description,
      categoryId: r.categoryId,
      price: r.priceTenge / 100,
      stock: r.stock,
      visible: r.status === 'active',
      moderation: r.moderationHiddenAt ? { reason: r.moderationReason ?? '' } : null,
      colors: variants.filter((v) => v.productId === r.id && v.name === 'color').map((v) => v.value),
      sizes: variants.filter((v) => v.productId === r.id && v.name === 'size').map((v) => v.value),
      photos: media
        .filter((m) => m.productId === r.id)
        .map((m) => ({ id: m.id, url: this.media.url(m.path)!, thumbUrl: this.media.url(m.thumbPath)!, width: m.width, height: m.height })),
      views: r.views,
      createdAt: r.createdAt.toISOString(),
      updatedAt: r.updatedAt.toISOString(),
    }));
  }
}
