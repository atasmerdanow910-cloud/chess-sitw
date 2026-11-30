import { Body, Controller, Delete, Get, HttpCode, HttpStatus, Param, Post, Query, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { AuthUser, CurrentUser, Public, Roles } from '../common/auth-user';
import { RateLimit } from '../common/rate-limit';
import { UuidPipe } from '../common/uuid.pipe';
import { MediaView } from './chat-media.service';
import { ChatsQuery, MarkDto, MessagesQuery, OpenChatDto, OpenShopChatDto, ReportDto, SendMessageDto } from './chat.dto';
import { ChatService, ConversationView, MessageView } from './chat.service';
import { ChatMediaService } from './chat-media.service';

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
const conversationId = new UuidPipe('Conversation');

/**
 * Chats of the signed-in user. Every route finds the user's side of the conversation on the server;
 * ids of other people's conversations answer "not found".
 */
@Controller('chats')
export class ChatsController {
  constructor(private readonly chat: ChatService) {}

  @Get()
  list(@CurrentUser() user: AuthUser, @Query() q: ChatsQuery): Promise<{ items: ConversationView[]; hasMore: boolean }> {
    return this.chat.list(user, q);
  }

  /** Conversations with unread messages: the badge on the Chats tab. */
  @Get('unread')
  async unread(@CurrentUser() user: AuthUser): Promise<{ conversations: number }> {
    return { conversations: await this.chat.unreadCount(user.id, user.role) };
  }

  /** Opens the conversation with a shop, creating it on first use. Spam guard: new chats are limited per day. */
  @Post()
  @HttpCode(HttpStatus.OK)
  @RateLimit({ name: 'chat-open', limit: 60, windowMs: HOUR })
  open(@CurrentUser() user: AuthUser, @Body() dto: OpenChatDto): Promise<ConversationView> {
    return this.chat.openAsBuyer(user, dto.shopId);
  }

  @Get(':id')
  get(@CurrentUser() user: AuthUser, @Param('id', conversationId) id: string): Promise<ConversationView> {
    return this.chat.get(user, id);
  }

  @Get(':id/messages')
  messages(@CurrentUser() user: AuthUser, @Param('id', conversationId) id: string, @Query() q: MessagesQuery) {
    return this.chat.messages(user, id, q);
  }

  /** 201 for a new message, 200 when the app repeated one that already arrived. */
  @Post(':id/messages')
  @RateLimit({ name: 'chat-send', limit: 30, windowMs: MINUTE }, { name: 'chat-send-day', limit: 1500, windowMs: DAY })
  async send(
    @CurrentUser() user: AuthUser,
    @Param('id', conversationId) id: string,
    @Body() dto: SendMessageDto,
    @Res({ passthrough: true }) res: Response,
  ): Promise<MessageView> {
    const { message, created } = await this.chat.send(user, id, dto);
    res.status(created ? HttpStatus.CREATED : HttpStatus.OK);
    return message;
  }

  @Post(':id/read')
  @HttpCode(HttpStatus.OK)
  read(@CurrentUser() user: AuthUser, @Param('id', conversationId) id: string, @Body() dto: MarkDto): Promise<{ readSeq: number }> {
    return this.chat.markRead(user, id, dto.seq);
  }

  @Post(':id/block')
  @HttpCode(HttpStatus.OK)
  block(@CurrentUser() user: AuthUser, @Param('id', conversationId) id: string): Promise<ConversationView> {
    return this.chat.setBlocked(user, id, true);
  }

  @Delete(':id/block')
  unblock(@CurrentUser() user: AuthUser, @Param('id', conversationId) id: string): Promise<ConversationView> {
    return this.chat.setBlocked(user, id, false);
  }

  /** Multipart: "file", "kind" (photo, video, voice), optional "thumb" (video preview) and "durationMs". */
  @Post(':id/media')
  @RateLimit({ name: 'chat-media', limit: 60, windowMs: HOUR }, { name: 'chat-media-day', limit: 300, windowMs: DAY })
  upload(@CurrentUser() user: AuthUser, @Param('id', conversationId) id: string, @Req() req: Request, @Res({ passthrough: true }) res: Response): Promise<MediaView> {
    return this.chat.upload(user, id, req, res);
  }
}

/** A shop writes first only to a buyer of one of its orders (owner's decision). */
@Controller('seller/chats')
@Roles('seller')
export class SellerChatsController {
  constructor(private readonly chat: ChatService) {}

  @Post()
  @HttpCode(HttpStatus.OK)
  @RateLimit({ name: 'chat-open', limit: 60, windowMs: HOUR })
  open(@CurrentUser() user: AuthUser, @Body() dto: OpenShopChatDto): Promise<ConversationView> {
    return this.chat.openAsShop(user, dto.orderId);
  }
}

/** Complaints (the owner's moderation list comes on day 7). */
@Controller('reports')
export class ReportsController {
  constructor(private readonly chat: ChatService) {}

  @Post()
  @HttpCode(HttpStatus.NO_CONTENT)
  @RateLimit({ name: 'report', limit: 20, windowMs: HOUR })
  async report(@CurrentUser() user: AuthUser, @Body() dto: ReportDto): Promise<void> {
    await this.chat.report(user, dto);
  }
}

/**
 * Chat files by temporary signed link. No sign-in header here (picture and audio players can't
 * always send one): the link itself is the permission, given only to the two people of the
 * conversation, and it expires.
 */
@Controller('chat-media')
export class ChatMediaController {
  constructor(private readonly files: ChatMediaService) {}

  @Public()
  @Get(':id/:variant')
  serve(
    @Param('id', new UuidPipe('File')) id: string,
    @Param('variant') variant: string,
    @Query('e') expires: unknown,
    @Query('s') signature: unknown,
    @Res() res: Response,
  ): Promise<void> {
    return this.files.serve(id, variant, expires, signature, res);
  }
}
