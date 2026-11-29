import { Controller, Delete, Get, HttpCode, HttpStatus, Param, Put } from '@nestjs/common';
import { ProductCard } from '../catalog/catalog.service';
import { AuthUser, CurrentUser } from '../common/auth-user';
import { UuidPipe } from '../common/uuid.pipe';
import { FavoritesService } from './favorites.service';

/** Saved products of the signed-in user (any role). Guests are asked to sign in by the app. */
@Controller('favorites')
export class FavoritesController {
  constructor(private readonly favorites: FavoritesService) {}

  @Get()
  async list(@CurrentUser() user: AuthUser): Promise<{ items: ProductCard[] }> {
    return { items: await this.favorites.list(user.id) };
  }

  /** Only the ids: the app uses them to fill in the hearts on every product tile. */
  @Get('ids')
  async ids(@CurrentUser() user: AuthUser): Promise<{ ids: string[] }> {
    return { ids: await this.favorites.ids(user.id) };
  }

  @Put(':productId')
  @HttpCode(HttpStatus.NO_CONTENT)
  add(@CurrentUser() user: AuthUser, @Param('productId', new UuidPipe('Product')) productId: string): Promise<void> {
    return this.favorites.add(user.id, productId);
  }

  @Delete(':productId')
  @HttpCode(HttpStatus.NO_CONTENT)
  remove(@CurrentUser() user: AuthUser, @Param('productId', new UuidPipe('Product')) productId: string): Promise<void> {
    return this.favorites.remove(user.id, productId);
  }
}
