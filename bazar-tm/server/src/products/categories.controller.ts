import { Controller, Get, Inject } from '@nestjs/common';
import { asc, eq } from 'drizzle-orm';
import { Public } from '../common/auth-user';
import { DB, Db } from '../db/db.module';
import { categories } from '../db/schema';

export interface CategoryView {
  id: string;
  parentId: string | null;
  nameRu: string;
  nameTk: string;
  icon: string;
}

/** Category list for the catalog and the product form, in both languages. The owner edits it on Day 7. */
@Public()
@Controller('categories')
export class CategoriesController {
  constructor(@Inject(DB) private readonly db: Db) {}

  @Get()
  async list(): Promise<{ items: CategoryView[] }> {
    const rows = await this.db
      .select({ id: categories.id, parentId: categories.parentId, nameRu: categories.nameRu, nameTk: categories.nameTk, icon: categories.icon })
      .from(categories)
      .where(eq(categories.isActive, true))
      .orderBy(asc(categories.sort), asc(categories.id));
    return { items: rows };
  }
}
