import { HttpStatus, Inject, Injectable } from '@nestjs/common';
import { and, count, desc, eq } from 'drizzle-orm';
import { cardColumns, CatalogService, productVisible, ProductCard } from '../catalog/catalog.service';
import { ApiError } from '../common/api-error';
import { DB, Db } from '../db/db.module';
import { favorites, products, shops } from '../db/schema';

/** Enough for any real shopper; stops one account from filling the table. */
export const MAX_FAVORITES = 500;

/**
 * A user's saved products, kept on the server so they follow the account to another phone.
 * Every query is limited to the signed-in user: nobody can read or change another person's list.
 * A product that gets hidden stays saved and comes back when the shop shows it again.
 */
@Injectable()
export class FavoritesService {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly catalog: CatalogService,
  ) {}

  async list(userId: string): Promise<ProductCard[]> {
    const rows = await this.db
      .select(cardColumns)
      .from(favorites)
      .innerJoin(products, eq(products.id, favorites.productId))
      .innerJoin(shops, eq(shops.id, products.shopId))
      .where(and(eq(favorites.userId, userId), productVisible))
      .orderBy(desc(favorites.createdAt))
      .limit(MAX_FAVORITES);
    return this.catalog.cards(rows);
  }

  async ids(userId: string): Promise<string[]> {
    const rows = await this.db
      .select({ id: favorites.productId })
      .from(favorites)
      .innerJoin(products, eq(products.id, favorites.productId))
      .innerJoin(shops, eq(shops.id, products.shopId))
      .where(and(eq(favorites.userId, userId), productVisible));
    return rows.map((r) => r.id);
  }

  /** Saving twice is fine (nothing changes); only products that are in the catalog can be saved. */
  async add(userId: string, productId: string): Promise<void> {
    await this.catalog.ensureVisible(productId);
    const [{ n }] = await this.db.select({ n: count() }).from(favorites).where(eq(favorites.userId, userId));
    if (n >= MAX_FAVORITES) {
      throw new ApiError('too_many_favorites', HttpStatus.BAD_REQUEST, `At most ${MAX_FAVORITES} saved products`);
    }
    await this.db.insert(favorites).values({ userId, productId }).onConflictDoNothing();
  }

  /** Removing something that is not saved is not an error: the result is the same. */
  async remove(userId: string, productId: string): Promise<void> {
    await this.db.delete(favorites).where(and(eq(favorites.userId, userId), eq(favorites.productId, productId)));
  }
}
