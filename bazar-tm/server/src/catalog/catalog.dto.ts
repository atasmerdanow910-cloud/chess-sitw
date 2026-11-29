import { applyDecorators } from '@nestjs/common';
import { Type } from 'class-transformer';
import { IsIn, IsInt, IsNumber, IsOptional, IsString, IsUUID, Matches, Max, MaxLength, Min } from 'class-validator';

export const PRODUCT_SORTS = ['popular', 'new', 'cheap', 'expensive'] as const;
export type ProductSort = (typeof PRODUCT_SORTS)[number];
export const SHOP_SORTS = ['popular', 'new'] as const;
export type ShopSort = (typeof SHOP_SORTS)[number];

/** Pages are small (slow mobile internet) and can't go absurdly deep (expensive OFFSET). */
const PAGE_MAX = 50;
const OFFSET_MAX = 5000;

/** Manat with up to 2 decimals, from a query string. */
const Price = () =>
  applyDecorators(Type(() => Number), IsNumber({ maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false }), Min(0), Max(10_000_000));

export class CatalogProductsQuery {
  /** Words from a title in any language; case and accents don't matter. */
  @IsOptional()
  @IsString()
  @MaxLength(60)
  search?: string;

  @IsOptional()
  @IsString()
  @Matches(/^[a-z][a-z0-9-]{1,39}$/)
  categoryId?: string;

  /** All products of one shop (the shop page). */
  @IsOptional()
  @IsUUID()
  shopId?: string;

  @IsOptional()
  @Price()
  priceMin?: number;

  @IsOptional()
  @Price()
  priceMax?: number;

  @IsOptional()
  @IsIn(PRODUCT_SORTS)
  sort: ProductSort = 'popular';

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(PAGE_MAX)
  limit = 20;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(OFFSET_MAX)
  offset = 0;
}

export class CatalogShopsQuery {
  @IsOptional()
  @IsString()
  @MaxLength(60)
  search?: string;

  @IsOptional()
  @IsIn(SHOP_SORTS)
  sort: ShopSort = 'popular';

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(PAGE_MAX)
  limit = 20;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(OFFSET_MAX)
  offset = 0;
}
