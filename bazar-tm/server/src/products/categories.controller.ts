import { Controller, Get } from '@nestjs/common';
import { CatalogService, CategoryView } from '../catalog/catalog.service';
import { Public } from '../common/auth-user';

export type { CategoryView } from '../catalog/catalog.service';

/** Category list for the catalog and the product form, in both languages. The owner edits it on Day 7. */
@Public()
@Controller('categories')
export class CategoriesController {
  constructor(private readonly catalog: CatalogService) {}

  @Get()
  async list(): Promise<{ items: CategoryView[] }> {
    return { items: await this.catalog.categories() };
  }
}
