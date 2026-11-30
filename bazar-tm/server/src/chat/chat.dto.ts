import { Type } from 'class-transformer';
import { IsIn, IsInt, IsOptional, IsString, IsUUID, Matches, Max, MaxLength, Min } from 'class-validator';
import { MULTILINE, Trim } from '../common/validation';

/** A buyer opens the conversation with a shop (from the shop, a product or an order page). */
export class OpenChatDto {
  @IsUUID()
  shopId!: string;
}

/** A shop may write first only to a buyer who ordered from it (owner's decision for day 6). */
export class OpenShopChatDto {
  @IsUUID()
  orderId!: string;
}

export class SendMessageDto {
  /** Made by the app for each message; a repeat after a dropped connection is not a second message. */
  @IsUUID()
  clientId!: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(2000)
  @Matches(MULTILINE)
  text?: string;

  /** A photo, video or voice message uploaded to this conversation first (POST /chats/:id/media). */
  @IsOptional()
  @IsUUID()
  mediaId?: string;

  /** "About this product": a card of one of the shop's products. */
  @IsOptional()
  @IsUUID()
  productId?: string;

  /** "About this order": a card of one of the buyer's orders in this shop. */
  @IsOptional()
  @IsUUID()
  orderId?: string;
}

export class ChatsQuery {
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(50)
  limit = 30;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(5000)
  offset = 0;
}

/** Older messages: before=<seq> (default: the newest). Catching up after a reconnect: after=<seq>. */
export class MessagesQuery {
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  before?: number;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  after?: number;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(100)
  limit = 50;
}

export class MarkDto {
  @IsInt()
  @Min(0)
  seq!: number;
}

export const REPORT_TARGETS = ['conversation', 'message', 'shop', 'product', 'review'] as const;
export const REPORT_REASONS = ['fraud', 'prohibited', 'wrong_info', 'spam', 'rude', 'other'] as const;

export class ReportDto {
  @IsIn(REPORT_TARGETS)
  targetType!: (typeof REPORT_TARGETS)[number];

  @IsUUID()
  targetId!: string;

  @IsIn(REPORT_REASONS)
  reason!: (typeof REPORT_REASONS)[number];

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(500)
  @Matches(MULTILINE)
  note?: string;
}
