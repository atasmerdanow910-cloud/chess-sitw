import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  HttpStatus,
  Inject,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Put,
  Query,
  UploadedFile,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { eq } from 'drizzle-orm';
import { invalidPhone } from '../auth/auth.service';
import { ApiError } from '../common/api-error';
import { AuthUser, CurrentUser, Roles } from '../common/auth-user';
import { normalizePhone } from '../common/phone';
import { searchKey } from '../common/search';
import { RateLimit } from '../common/rate-limit';
import { DB, Db } from '../db/db.module';
import { ShopRow, shops } from '../db/schema';
import { MAX_UPLOAD_BYTES, MediaService } from '../media/media.service';
import { CreateProductDto, ListProductsQuery, PhotoOrderDto, UpdateProductDto, UpdateShopDto } from '../products/products.dto';
import { ProductsService, ProductView } from '../products/products.service';
import { PlanView, planView, PlatformService, subscriptionOf, SubscriptionView } from '../admin/platform.service';
import { ratingOf, RatingView } from '../catalog/catalog.service';
import { SellerStatsService, SellerStatsView } from './seller-stats';

export interface ShopProfileView {
  id: string;
  name: string;
  status: ShopRow['status'];
  subscriptionUntil: string | null;
  description: string;
  address: string;
  phone: string;
  hours: string;
  legalName: string;
  returnPolicy: string;
  logoUrl: string | null;
  productCount: number;
  /** The tariff and its product limit (null: no limit). */
  plan: PlanView;
  /** Paid, ending soon, in the grace days, hidden: the seller panel shows it on top. */
  subscription: SubscriptionView;
  /** The shop's link and QR code: https://<site>/s/<code>. */
  code: string;
  verified: boolean;
  rating: RatingView;
}

/** One photo per request, at most 8 MB; the phone already shrinks it to about 1280 px. */
const upload = FileInterceptor('file', { limits: { fileSize: MAX_UPLOAD_BYTES, files: 1, fields: 2, parts: 4 } });
const HOUR = 60 * 60_000;

function requireFile(file?: Express.Multer.File): Buffer {
  if (!file?.buffer?.length) throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'Attach a photo in the "file" field', { fields: ['file'] });
  return file.buffer;
}

/**
 * Seller panel API. The shop is always found from the signed-in seller, never from an id
 * in the request, so one seller can't reach another seller's shop (spec, section 7).
 */
@Controller('seller')
@Roles('seller')
export class SellerController {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly productsService: ProductsService,
    private readonly media: MediaService,
    private readonly platform: PlatformService,
    private readonly statsService: SellerStatsService,
  ) {}

  /** Views, orders by day and status, money of handed-over orders, popular products, rating. */
  @Get('stats')
  async stats(@CurrentUser() user: AuthUser): Promise<SellerStatsView> {
    return this.statsService.forShop(await this.productsService.shopFor(user.id));
  }

  /** Tariffs and their prices, for the seller to see what to pay for. */
  @Get('plans')
  async plans(): Promise<{ items: PlanView[] }> {
    return { items: await this.platform.plans(false) };
  }

  @Get('shop')
  async shop(@CurrentUser() user: AuthUser): Promise<ShopProfileView> {
    return this.view(await this.productsService.shopFor(user.id));
  }

  @Patch('shop')
  async updateShop(@CurrentUser() user: AuthUser, @Body() dto: UpdateShopDto): Promise<ShopProfileView> {
    const shop = await this.productsService.shopFor(user.id, true);
    // An empty field (or just the "+993" prefix) clears the shop phone.
    let phone: string | null | undefined;
    if (dto.phone !== undefined) {
      const digits = dto.phone.replace(/\D/g, '');
      phone = digits === '' || digits === '993' ? null : normalizePhone(dto.phone);
      if (phone === null && digits !== '' && digits !== '993') throw invalidPhone();
    }
    const clean = (v?: string) => (v === undefined ? undefined : v.trim() || null);
    const [row] = await this.db
      .update(shops)
      .set({
        ...(dto.name !== undefined && { name: dto.name, searchKey: searchKey(dto.name) }),
        ...(dto.description !== undefined && { description: clean(dto.description) }),
        ...(dto.address !== undefined && { address: clean(dto.address) }),
        ...(phone !== undefined && { phone }),
        ...(dto.hours !== undefined && { hours: clean(dto.hours) }),
        ...(dto.legalName !== undefined && { legalName: clean(dto.legalName) }),
        ...(dto.returnPolicy !== undefined && { returnPolicy: clean(dto.returnPolicy) }),
        updatedAt: new Date(),
      })
      .where(eq(shops.id, shop.id))
      .returning();
    return this.view(row);
  }

  @Post('shop/logo')
  @HttpCode(HttpStatus.OK)
  @RateLimit({ name: 'upload', limit: 60, windowMs: HOUR })
  @UseInterceptors(upload)
  async uploadLogo(@CurrentUser() user: AuthUser, @UploadedFile() file?: Express.Multer.File): Promise<ShopProfileView> {
    const shop = await this.productsService.shopFor(user.id, true);
    const saved = await this.media.saveLogo(shop.id, requireFile(file));
    const [row] = await this.db.update(shops).set({ logo: saved.path, updatedAt: new Date() }).where(eq(shops.id, shop.id)).returning();
    await this.media.remove(shop.logo, shop.logo?.replace(/\.webp$/, '_t.webp'));
    return this.view(row);
  }

  @Delete('shop/logo')
  async deleteLogo(@CurrentUser() user: AuthUser): Promise<ShopProfileView> {
    const shop = await this.productsService.shopFor(user.id, true);
    const [row] = await this.db.update(shops).set({ logo: null, updatedAt: new Date() }).where(eq(shops.id, shop.id)).returning();
    await this.media.remove(shop.logo, shop.logo?.replace(/\.webp$/, '_t.webp'));
    return this.view(row);
  }

  @Get('products')
  async list(@CurrentUser() user: AuthUser, @Query() query: ListProductsQuery): Promise<{ items: ProductView[]; total: number }> {
    const shop = await this.productsService.shopFor(user.id);
    return this.productsService.list(shop.id, query);
  }

  @Post('products')
  async create(@CurrentUser() user: AuthUser, @Body() dto: CreateProductDto): Promise<ProductView> {
    const shop = await this.productsService.shopFor(user.id, true);
    return this.productsService.create(shop.id, dto);
  }

  @Get('products/:id')
  async get(@CurrentUser() user: AuthUser, @Param('id', new ParseUUIDPipe()) id: string): Promise<ProductView> {
    const shop = await this.productsService.shopFor(user.id);
    return this.productsService.get(shop.id, id);
  }

  @Patch('products/:id')
  async update(@CurrentUser() user: AuthUser, @Param('id', new ParseUUIDPipe()) id: string, @Body() dto: UpdateProductDto): Promise<ProductView> {
    const shop = await this.productsService.shopFor(user.id, true);
    return this.productsService.update(shop.id, id, dto);
  }

  @Delete('products/:id')
  @HttpCode(HttpStatus.NO_CONTENT)
  async remove(@CurrentUser() user: AuthUser, @Param('id', new ParseUUIDPipe()) id: string): Promise<void> {
    const shop = await this.productsService.shopFor(user.id, true);
    await this.productsService.remove(shop.id, id);
  }

  @Post('products/:id/photos')
  @RateLimit({ name: 'upload', limit: 60, windowMs: HOUR })
  @UseInterceptors(upload)
  async addPhoto(
    @CurrentUser() user: AuthUser,
    @Param('id', new ParseUUIDPipe()) id: string,
    @UploadedFile() file?: Express.Multer.File,
  ): Promise<ProductView> {
    const shop = await this.productsService.shopFor(user.id, true);
    return this.productsService.addPhoto(shop.id, id, requireFile(file));
  }

  @Delete('products/:id/photos/:photoId')
  async removePhoto(
    @CurrentUser() user: AuthUser,
    @Param('id', new ParseUUIDPipe()) id: string,
    @Param('photoId', new ParseUUIDPipe()) photoId: string,
  ): Promise<ProductView> {
    const shop = await this.productsService.shopFor(user.id, true);
    return this.productsService.removePhoto(shop.id, id, photoId);
  }

  @Put('products/:id/photos/order')
  async orderPhotos(@CurrentUser() user: AuthUser, @Param('id', new ParseUUIDPipe()) id: string, @Body() dto: PhotoOrderDto): Promise<ProductView> {
    const shop = await this.productsService.shopFor(user.id, true);
    return this.productsService.orderPhotos(shop.id, id, dto.ids);
  }

  private async view(shop: ShopRow): Promise<ShopProfileView> {
    return {
      id: shop.id,
      name: shop.name,
      status: shop.status,
      subscriptionUntil: shop.subscriptionUntil?.toISOString() ?? null,
      description: shop.description ?? '',
      address: shop.address ?? '',
      phone: shop.phone ?? '',
      hours: shop.hours ?? '',
      legalName: shop.legalName ?? '',
      returnPolicy: shop.returnPolicy ?? '',
      logoUrl: this.media.url(shop.logo),
      productCount: await this.productsService.countInShop(shop.id),
      plan: planView(await this.platform.plan(shop.planId)),
      subscription: subscriptionOf(shop, await this.platform.settingsRow()),
      code: shop.publicCode,
      verified: shop.verified,
      rating: ratingOf(shop.ratingSum, shop.ratingCount),
    };
  }
}
