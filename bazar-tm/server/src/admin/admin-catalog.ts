import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  HttpStatus,
  Inject,
  Injectable,
  Param,
  Patch,
  PipeTransform,
  Post,
  UploadedFile,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { Type } from 'class-transformer';
import { IsBoolean, IsIn, IsInt, IsOptional, IsString, isUUID, Length, Matches, Max, MaxLength, Min } from 'class-validator';
import { randomBytes } from 'node:crypto';
import { and, asc, count, desc, eq, sql } from 'drizzle-orm';
import { AuditService } from '../audit/audit.service';
import { BannerView, bannerLinkWorks as linkWorks, bannerView } from '../catalog/catalog.service';
import { ApiError, errors } from '../common/api-error';
import { AuthUser, CurrentUser, Roles } from '../common/auth-user';
import { RateLimit } from '../common/rate-limit';
import { UuidPipe } from '../common/uuid.pipe';
import { PRINTABLE, PRINTABLE_OR_EMPTY, Trim } from '../common/validation';
import { DB, Db } from '../db/db.module';
import { BannerRow, banners, categories, products, shops } from '../db/schema';
import { MAX_UPLOAD_BYTES, MediaService } from '../media/media.service';

/** Icons the app can draw (Material icon names); the owner picks one of them for a category. */
export const CATEGORY_ICONS = [
  'checkroom',
  'directions_walk',
  'smartphone',
  'headphones',
  'chair',
  'toys',
  'spa',
  'watch',
  'category',
  'sports_soccer',
  'menu_book',
  'kitchen',
  'local_grocery_store',
  'pets',
  'directions_car',
  'build',
  'diamond',
  'local_florist',
  'computer',
  'tv',
] as const;

const CATEGORY_ID = /^[a-z][a-z0-9-]{1,39}$/;

/** Category ids in the path: anything else can't be a category (404, like a missing one). */
class CategoryIdPipe implements PipeTransform<string, string> {
  transform(value: string): string {
    if (!CATEGORY_ID.test(value)) throw errors.notFound('Category');
    return value;
  }
}

export class CreateCategoryDto {
  @Trim()
  @IsString()
  @Length(1, 60)
  @Matches(PRINTABLE)
  nameRu!: string;

  @Trim()
  @IsString()
  @Length(1, 60)
  @Matches(PRINTABLE)
  nameTk!: string;

  @IsOptional()
  @IsIn(CATEGORY_ICONS)
  icon?: (typeof CATEGORY_ICONS)[number];

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(10_000)
  sort?: number;
}

export class UpdateCategoryDto {
  @IsOptional()
  @Trim()
  @IsString()
  @Length(1, 60)
  @Matches(PRINTABLE)
  nameRu?: string;

  @IsOptional()
  @Trim()
  @IsString()
  @Length(1, 60)
  @Matches(PRINTABLE)
  nameTk?: string;

  @IsOptional()
  @IsIn(CATEGORY_ICONS)
  icon?: (typeof CATEGORY_ICONS)[number];

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(10_000)
  sort?: number;

  /** Hiding keeps the category's products (and their place): they just leave the category list. */
  @IsOptional()
  @IsBoolean()
  isActive?: boolean;
}

export interface AdminCategoryView {
  id: string;
  nameRu: string;
  nameTk: string;
  icon: string;
  sort: number;
  isActive: boolean;
  /** Products in it that are not deleted. */
  productCount: number;
}

const LINK_TYPES = ['none', 'shop', 'category'] as const;
type LinkType = BannerView['linkType'];

/** Fields of a new banner, sent with the picture (multipart form fields are text). */
export class CreateBannerDto {
  @IsOptional()
  @IsIn(LINK_TYPES)
  linkType?: LinkType;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  linkId?: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(80)
  @Matches(PRINTABLE_OR_EMPTY)
  title?: string;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(10_000)
  sort?: number;
}

export class UpdateBannerDto {
  @IsOptional()
  @IsIn(LINK_TYPES)
  linkType?: LinkType;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  linkId?: string | null;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(80)
  @Matches(PRINTABLE_OR_EMPTY)
  title?: string;

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(10_000)
  sort?: number;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;
}

export interface AdminBannerView extends BannerView {
  thumbUrl: string;
  sort: number;
  isActive: boolean;
  /** False when the shop or category it leads to is hidden now: buyers don't see the banner. */
  linkWorks: boolean;
  /** The shop's name for a banner that leads to a shop (the owner's list shows where it leads). */
  shopName: string | null;
  createdAt: string;
}

/** The name of the shop a banner leads to (written out: a one-table select leaves columns unqualified). */
const shopName = sql<string | null>`(select s.name from shops s where "banners"."link_type" = 'shop' and s.id::text = "banners"."link_id")`;

/** Banners the owner may keep (shown or not). */
const MAX_BANNERS = 30;

/** One picture per request, at most 8 MB, plus the four text fields. */
const bannerUpload = FileInterceptor('file', { limits: { fileSize: MAX_UPLOAD_BYTES, files: 1, fields: 4, parts: 6 } });

/**
 * The owner edits what every buyer sees first: the categories and the home banners (spec,
 * section 4). Categories are never deleted once used — hiding them keeps the products' place.
 */
@Injectable()
export class AdminCatalogService {
  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly media: MediaService,
    private readonly audit: AuditService,
  ) {}

  // ---- categories ------------------------------------------------------------------------------

  async categories(): Promise<AdminCategoryView[]> {
    // Written out with table names: inside a one-table select Drizzle leaves columns unqualified.
    const used = sql<number>`(select count(*) from products p where p.category_id = "categories"."id" and p.status <> 'deleted')`.mapWith(Number);
    const rows = await this.db
      .select({
        id: categories.id,
        nameRu: categories.nameRu,
        nameTk: categories.nameTk,
        icon: categories.icon,
        sort: categories.sort,
        isActive: categories.isActive,
        productCount: used,
      })
      .from(categories)
      .orderBy(asc(categories.sort), asc(categories.id));
    return rows;
  }

  async createCategory(owner: AuthUser, dto: CreateCategoryDto): Promise<AdminCategoryView> {
    const [{ last }] = await this.db.select({ last: sql<number>`coalesce(max(${categories.sort}), 0)`.mapWith(Number) }).from(categories);
    // A short random id: the owner never types it, and it never changes when the names do.
    const id = `c-${randomBytes(6).toString('hex')}`;
    await this.db.insert(categories).values({
      id,
      nameRu: dto.nameRu,
      nameTk: dto.nameTk,
      icon: dto.icon ?? 'category',
      sort: dto.sort ?? last + 10,
    });
    await this.audit.log(owner.id, 'category.create', 'category', id);
    return this.category(id);
  }

  async updateCategory(owner: AuthUser, id: string, dto: UpdateCategoryDto): Promise<AdminCategoryView> {
    await this.category(id);
    await this.db
      .update(categories)
      .set({
        ...(dto.nameRu !== undefined && { nameRu: dto.nameRu }),
        ...(dto.nameTk !== undefined && { nameTk: dto.nameTk }),
        ...(dto.icon !== undefined && { icon: dto.icon }),
        ...(dto.sort !== undefined && { sort: dto.sort }),
        ...(dto.isActive !== undefined && { isActive: dto.isActive }),
      })
      .where(eq(categories.id, id));
    await this.audit.log(owner.id, 'category.update', 'category', id, { ...dto });
    return this.category(id);
  }

  /** Only a category nothing refers to (a mistake just made); a used one is hidden instead. */
  async deleteCategory(owner: AuthUser, id: string): Promise<void> {
    await this.category(id);
    const [{ n }] = await this.db.select({ n: count() }).from(products).where(eq(products.categoryId, id));
    const [{ children }] = await this.db.select({ children: count() }).from(categories).where(eq(categories.parentId, id));
    const [{ linked }] = await this.db
      .select({ linked: count() })
      .from(banners)
      .where(and(eq(banners.linkType, 'category'), eq(banners.linkId, id)));
    if (n + children + linked > 0) {
      throw new ApiError('category_in_use', HttpStatus.CONFLICT, 'The category has products or banners: hide it instead', { products: n, banners: linked });
    }
    await this.db.delete(categories).where(eq(categories.id, id));
    await this.audit.log(owner.id, 'category.delete', 'category', id);
  }

  private async category(id: string): Promise<AdminCategoryView> {
    const row = (await this.categories()).find((c) => c.id === id);
    if (!row) throw errors.notFound('Category');
    return row;
  }

  // ---- banners ---------------------------------------------------------------------------------

  async banners(): Promise<AdminBannerView[]> {
    const rows = await this.db
      .select({ banner: banners, works: sql<boolean>`(${linkWorks})`, shopName })
      .from(banners)
      .orderBy(asc(banners.sort), desc(banners.createdAt));
    return rows.map((r) => this.adminView(r.banner, r.works === true, r.shopName));
  }

  async createBanner(owner: AuthUser, file: Buffer, dto: CreateBannerDto): Promise<AdminBannerView> {
    const [{ n }] = await this.db.select({ n: count() }).from(banners);
    if (n >= MAX_BANNERS) {
      throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, `At most ${MAX_BANNERS} banners: delete old ones first`);
    }
    const link = await this.checkLink(dto.linkType ?? 'none', dto.linkId || null);
    const [{ last }] = await this.db.select({ last: sql<number>`coalesce(max(${banners.sort}), 0)`.mapWith(Number) }).from(banners);
    const saved = await this.media.saveBanner(file);
    try {
      const [row] = await this.db
        .insert(banners)
        .values({
          imagePath: saved.path,
          thumbPath: saved.thumbPath,
          width: saved.width,
          height: saved.height,
          ...link,
          title: dto.title ?? '',
          sort: dto.sort ?? last + 10,
        })
        .returning();
      await this.audit.log(owner.id, 'banner.create', 'banner', row.id, { linkType: row.linkType, linkId: row.linkId });
      return this.banner(row.id);
    } catch (error) {
      await this.media.remove(saved.path, saved.thumbPath);
      throw error;
    }
  }

  async updateBanner(owner: AuthUser, id: string, dto: UpdateBannerDto): Promise<AdminBannerView> {
    const current = await this.banner(id);
    const linkChanged = dto.linkType !== undefined || dto.linkId !== undefined;
    const link = linkChanged
      ? await this.checkLink(dto.linkType ?? current.linkType, dto.linkId === undefined ? current.linkId : dto.linkId || null)
      : {};
    await this.db
      .update(banners)
      .set({
        ...link,
        ...(dto.title !== undefined && { title: dto.title }),
        ...(dto.sort !== undefined && { sort: dto.sort }),
        ...(dto.isActive !== undefined && { isActive: dto.isActive }),
      })
      .where(eq(banners.id, id));
    await this.audit.log(owner.id, 'banner.update', 'banner', id, { ...dto });
    return this.banner(id);
  }

  async deleteBanner(owner: AuthUser, id: string): Promise<void> {
    const [row] = await this.db.delete(banners).where(eq(banners.id, id)).returning();
    if (!row) throw errors.notFound('Banner');
    await this.media.remove(row.imagePath, row.thumbPath);
    await this.audit.log(owner.id, 'banner.delete', 'banner', id);
  }

  private async banner(id: string): Promise<AdminBannerView> {
    const [row] = await this.db
      .select({ banner: banners, works: sql<boolean>`(${linkWorks})`, shopName })
      .from(banners)
      .where(eq(banners.id, id))
      .limit(1);
    if (!row) throw errors.notFound('Banner');
    return this.adminView(row.banner, row.works === true, row.shopName);
  }

  /** A banner leads to an existing shop or category, or nowhere. */
  private async checkLink(type: LinkType, id: string | null): Promise<{ linkType: LinkType; linkId: string | null }> {
    const invalid = () => new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'The banner link leads nowhere', { fields: ['linkId'] });
    if (type === 'none') return { linkType: 'none', linkId: null };
    if (!id) throw invalid();
    if (type === 'shop') {
      if (!isUUID(id)) throw invalid();
      const [shop] = await this.db.select({ id: shops.id }).from(shops).where(eq(shops.id, id)).limit(1);
      if (!shop) throw invalid();
    } else {
      if (!CATEGORY_ID.test(id)) throw invalid();
      const [cat] = await this.db.select({ id: categories.id }).from(categories).where(eq(categories.id, id)).limit(1);
      if (!cat) throw invalid();
    }
    return { linkType: type, linkId: id };
  }

  private adminView(r: BannerRow, works: boolean, shopName: string | null): AdminBannerView {
    return {
      ...bannerView(r, this.media),
      thumbUrl: this.media.url(r.thumbPath)!,
      sort: r.sort,
      isActive: r.isActive,
      linkWorks: works,
      shopName,
      createdAt: r.createdAt.toISOString(),
    };
  }
}

function requirePicture(file?: Express.Multer.File): Buffer {
  if (!file?.buffer?.length) throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'Attach a picture in the "file" field', { fields: ['file'] });
  return file.buffer;
}

@Controller('admin')
@Roles('owner')
export class AdminCatalogController {
  constructor(private readonly service: AdminCatalogService) {}

  @Get('categories')
  async categories(): Promise<{ items: AdminCategoryView[]; icons: readonly string[] }> {
    return { items: await this.service.categories(), icons: CATEGORY_ICONS };
  }

  @Post('categories')
  createCategory(@CurrentUser() owner: AuthUser, @Body() dto: CreateCategoryDto): Promise<AdminCategoryView> {
    return this.service.createCategory(owner, dto);
  }

  @Patch('categories/:id')
  updateCategory(@CurrentUser() owner: AuthUser, @Param('id', new CategoryIdPipe()) id: string, @Body() dto: UpdateCategoryDto): Promise<AdminCategoryView> {
    return this.service.updateCategory(owner, id, dto);
  }

  @Delete('categories/:id')
  @HttpCode(HttpStatus.NO_CONTENT)
  deleteCategory(@CurrentUser() owner: AuthUser, @Param('id', new CategoryIdPipe()) id: string): Promise<void> {
    return this.service.deleteCategory(owner, id);
  }

  @Get('banners')
  async banners(): Promise<{ items: AdminBannerView[] }> {
    return { items: await this.service.banners() };
  }

  @Post('banners')
  @RateLimit({ name: 'upload', limit: 60, windowMs: 3600_000 })
  @UseInterceptors(bannerUpload)
  createBanner(@CurrentUser() owner: AuthUser, @Body() dto: CreateBannerDto, @UploadedFile() file?: Express.Multer.File): Promise<AdminBannerView> {
    return this.service.createBanner(owner, requirePicture(file), dto);
  }

  @Patch('banners/:id')
  updateBanner(@CurrentUser() owner: AuthUser, @Param('id', new UuidPipe('Banner')) id: string, @Body() dto: UpdateBannerDto): Promise<AdminBannerView> {
    return this.service.updateBanner(owner, id, dto);
  }

  @Delete('banners/:id')
  @HttpCode(HttpStatus.NO_CONTENT)
  deleteBanner(@CurrentUser() owner: AuthUser, @Param('id', new UuidPipe('Banner')) id: string): Promise<void> {
    return this.service.deleteBanner(owner, id);
  }
}
