import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  Max,
  MaxLength,
  Min,
  ValidateNested,
} from 'class-validator';
import { MULTILINE, PRINTABLE, PRINTABLE_OR_EMPTY, Trim } from '../common/validation';

/**
 * One line of an order: which product, how many, which colour and size. There is no price and no
 * shop here on purpose: the server takes both from the database (spec, section 7).
 */
export class OrderItemDto {
  @IsUUID()
  productId!: string;

  @IsInt()
  @Min(1)
  @Max(99)
  qty!: number;

  @IsOptional()
  @IsString()
  @Length(1, 40)
  @Matches(PRINTABLE)
  color?: string;

  @IsOptional()
  @IsString()
  @Length(1, 40)
  @Matches(PRINTABLE)
  size?: string;
}

export class PlaceOrderDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(50)
  @ValidateNested({ each: true })
  @Type(() => OrderItemDto)
  items!: OrderItemDto[];

  /** Only what the shop needs to hand the order over (spec, section 4). */
  @Trim()
  @IsString()
  @Length(1, 80)
  @Matches(PRINTABLE)
  customerName!: string;

  @IsString()
  @MaxLength(32)
  customerPhone!: string;

  @Trim()
  @IsString()
  @Length(1, 200)
  @Matches(PRINTABLE)
  address!: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(500)
  @Matches(MULTILINE)
  comment?: string;
}

export class CancelOrderDto {
  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(300)
  @Matches(PRINTABLE_OR_EMPTY)
  reason?: string;
}

export const SELLER_STATUSES = ['confirmed', 'shipping', 'delivered', 'cancelled'] as const;

export class ChangeOrderStatusDto {
  @IsIn(SELLER_STATUSES)
  status!: (typeof SELLER_STATUSES)[number];

  /** Required when the shop cancels: the buyer must know why. */
  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(300)
  @Matches(PRINTABLE_OR_EMPTY)
  reason?: string;
}

export class OrdersPageQuery {
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(50)
  limit = 20;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(5000)
  offset = 0;
}

/** "active" = everything that still needs the shop's work: new, confirmed and on the way. */
export const SELLER_FILTERS = ['active', 'new', 'confirmed', 'shipping', 'delivered', 'cancelled'] as const;

export class SellerOrdersQuery extends OrdersPageQuery {
  @IsOptional()
  @IsIn(SELLER_FILTERS)
  status?: (typeof SELLER_FILTERS)[number];
}
