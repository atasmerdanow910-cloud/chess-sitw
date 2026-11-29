import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayUnique,
  IsArray,
  IsBoolean,
  IsIn,
  IsInt,
  IsNumber,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  Max,
  MaxLength,
  Min,
} from 'class-validator';
import { PRINTABLE, PRINTABLE_OR_EMPTY, Trim } from '../common/validation';

/** Text with line breaks but without other control characters. */
const MULTILINE = /^(?:[\t\n\r]|[^\p{Cc}])*$/u;
const CATEGORY_ID = /^[a-z][a-z0-9-]{1,39}$/;

class ProductFields {
  @Trim()
  @IsString()
  @Length(1, 120)
  @Matches(PRINTABLE)
  title!: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(2000)
  @Matches(MULTILINE)
  description?: string;

  @IsString()
  @Matches(CATEGORY_ID)
  categoryId!: string;

  /** Manat, up to 2 decimals (tenge). */
  @IsNumber({ maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false })
  @Min(0.01)
  @Max(10_000_000)
  price!: number;

  @IsInt()
  @Min(0)
  @Max(1_000_000)
  stock!: number;

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(20)
  @ArrayUnique()
  @IsString({ each: true })
  @Length(1, 40, { each: true })
  @Matches(PRINTABLE, { each: true })
  colors?: string[];

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(20)
  @ArrayUnique()
  @IsString({ each: true })
  @Length(1, 40, { each: true })
  @Matches(PRINTABLE, { each: true })
  sizes?: string[];
}

export class CreateProductDto extends ProductFields {}

/** Every field is optional: only what is sent changes. */
export class UpdateProductDto {
  @IsOptional()
  @Trim()
  @IsString()
  @Length(1, 120)
  @Matches(PRINTABLE)
  title?: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(2000)
  @Matches(MULTILINE)
  description?: string;

  @IsOptional()
  @IsString()
  @Matches(CATEGORY_ID)
  categoryId?: string;

  @IsOptional()
  @IsNumber({ maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false })
  @Min(0.01)
  @Max(10_000_000)
  price?: number;

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(1_000_000)
  stock?: number;

  @IsOptional()
  @IsBoolean()
  visible?: boolean;

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(20)
  @ArrayUnique()
  @IsString({ each: true })
  @Length(1, 40, { each: true })
  @Matches(PRINTABLE, { each: true })
  colors?: string[];

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(20)
  @ArrayUnique()
  @IsString({ each: true })
  @Length(1, 40, { each: true })
  @Matches(PRINTABLE, { each: true })
  sizes?: string[];
}

export class ListProductsQuery {
  @IsOptional()
  @IsIn(['active', 'hidden'])
  status?: 'active' | 'hidden';

  @IsOptional()
  @IsString()
  @MaxLength(60)
  search?: string;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(100)
  limit = 50;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  offset = 0;
}

export class PhotoOrderDto {
  @IsArray()
  @ArrayMaxSize(10)
  @ArrayUnique()
  @IsUUID('all', { each: true })
  ids!: string[];
}

export class UpdateShopDto {
  @IsOptional()
  @Trim()
  @IsString()
  @Length(1, 80)
  @Matches(PRINTABLE)
  name?: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(600)
  @Matches(MULTILINE)
  description?: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(160)
  @Matches(PRINTABLE_OR_EMPTY)
  address?: string;

  @IsOptional()
  @IsString()
  @MaxLength(32)
  phone?: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(60)
  @Matches(PRINTABLE_OR_EMPTY)
  hours?: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(120)
  @Matches(PRINTABLE_OR_EMPTY)
  legalName?: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(1000)
  @Matches(MULTILINE)
  returnPolicy?: string;
}
