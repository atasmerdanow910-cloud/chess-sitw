import { Controller, Get, Param, Query, Req } from '@nestjs/common';
import type { Request } from 'express';
import { Public } from '../common/auth-user';
import { RateLimit } from '../common/rate-limit';
import { errors } from '../common/api-error';
import { UuidPipe } from '../common/uuid.pipe';
import { CatalogProductsQuery, CatalogShopsQuery } from './catalog.dto';
import { CatalogService, HomeView, Page, ProductCard, ProductDetail, ShopCard, ShopDetail } from './catalog.service';

const HOUR = 60 * 60_000;

/**
 * The buyer's catalog. Browsing needs no account (decision of Day 4): every route here is
 * public except the shop's phone. The general per-address limit applies to all of them.
 */
@Controller('catalog')
export class CatalogController {
  constructor(private readonly catalog: CatalogService) {}

  @Public()
  @Get('home')
  home(): Promise<HomeView> {
    return this.catalog.home();
  }

  @Public()
  @Get('products')
  products(@Query() query: CatalogProductsQuery): Promise<Page<ProductCard>> {
    return this.catalog.products(query);
  }

  @Public()
  @Get('products/:id')
  async product(@Param('id', new UuidPipe('Product')) id: string, @Req() req: Request): Promise<ProductDetail> {
    const detail = await this.catalog.product(id);
    await this.catalog.countView(id, req.ip ?? 'unknown');
    return detail;
  }

  @Public()
  @Get('shops')
  shops(@Query() query: CatalogShopsQuery): Promise<Page<ShopCard>> {
    return this.catalog.shops(query);
  }

  /** The shop of a link or QR code (/s/<code>): 8 letters and digits. */
  @Public()
  @Get('shops/by-code/:code')
  byCode(@Param('code') code: string): Promise<ShopDetail> {
    if (!/^[0-9a-z]{8}$/i.test(code)) throw errors.notFound('Shop');
    return this.catalog.shopByCode(code);
  }

  @Public()
  @Get('shops/:id')
  shop(@Param('id', new UuidPipe('Shop')) id: string): Promise<ShopDetail> {
    return this.catalog.shop(id);
  }

  /** Signed-in users only, 30 numbers an hour: enough to call shops, too few to harvest them for spam. */
  @Get('shops/:id/contact')
  @RateLimit({ name: 'contact', limit: 30, windowMs: HOUR })
  contact(@Param('id', new UuidPipe('Shop')) id: string): Promise<{ phone: string | null }> {
    return this.catalog.contact(id);
  }
}
