import { Body, Controller, Delete, Get, Header, Headers, HttpCode, HttpStatus, Inject, Injectable, OnModuleDestroy, OnModuleInit, Put } from '@nestjs/common';
import { IsIn, IsOptional, IsString, Matches, MaxLength } from 'class-validator';
import { and, eq, gt, inArray, isNotNull, isNull, lt, ne, or, sql } from 'drizzle-orm';
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { errors } from '../common/api-error';
import { AuthUser, CurrentUser, Public } from '../common/auth-user';
import { RATE_LIMIT_STORE, RateLimit, RateLimitStore } from '../common/rate-limit';
import { ApiError } from '../common/api-error';
import { ChatService } from '../chat/chat.service';
import { CONFIG } from '../config/config.module';
import { AppConfig, FirebaseClientConfig } from '../config/env';
import { DB, Db } from '../db/db.module';
import { devices, orders, sessions, users } from '../db/schema';
import { UsersService } from '../users/users.service';
import { PlatformService, subscriptionOf, SubscriptionState } from '../admin/platform.service';
import { BroadcastsService } from '../broadcasts/broadcasts';
import { PUSH_SENDER, PushSender } from './push.service';

export class RegisterDeviceDto {
  @IsIn(['android', 'ios', 'web'])
  platform!: 'android' | 'ios' | 'web';

  /** Firebase token of this phone; absent when Google services are not available on it. */
  @IsOptional()
  @IsString()
  @MaxLength(4096)
  @Matches(/^[\w:.-]+$/)
  pushToken?: string;
}

export interface Registered {
  id: string;
  /** Lets the phone ask "anything new?" in the background without the sign-in tokens. Shown once. */
  pollToken: string;
}

const sha256 = (value: string) => createHash('sha256').update(value).digest('hex');
const POLL_WINDOW_MS = 3600_000;
/** A phone checks about every 15 minutes; a few more for app starts. */
const POLLS_PER_HOUR = 30;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** What the background check learns: counts only, plus the seller's paying state for a reminder. */
export interface PollResult {
  chats: number;
  orders: number;
  /** Sellers only, when paying needs attention (ending soon, grace days, hidden). */
  subscription: { state: SubscriptionState; daysLeft: number | null; paidUntil: string | null } | null;
  /** The platform owner's messages the user has not opened yet. */
  announcements: number;
}

/**
 * Phones of signed-in users: where to send push notifications, and a background-check key for
 * phones without Google services (the owner's choice: both ways). The key opens only one thing —
 * the number of unread conversations and waiting orders, no texts, no names — and dies with the
 * session (signing out, "sign out everywhere", a block).
 */
@Injectable()
export class DevicesService implements OnModuleInit, OnModuleDestroy {
  private timer: NodeJS.Timeout | null = null;

  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly chat: ChatService,
    private readonly usersService: UsersService,
    @Inject(RATE_LIMIT_STORE) private readonly limits: RateLimitStore,
    private readonly platform: PlatformService,
    private readonly broadcasts: BroadcastsService,
  ) {}

  onModuleInit(): void {
    this.timer = setInterval(() => void this.cleanup().catch(() => undefined), 6 * 3600_000);
    this.timer.unref();
  }

  onModuleDestroy(): void {
    if (this.timer) clearInterval(this.timer);
  }

  /** Registers (or refreshes) this session's phone. Every call gives a new background-check key. */
  async register(user: AuthUser, dto: RegisterDeviceDto): Promise<Registered> {
    const secret = randomBytes(32).toString('base64url');
    const id = await this.db.transaction(async (tx) => {
      // A push token belongs to one phone: if another account signed in on it before, it moves here.
      if (dto.pushToken) {
        await tx
          .update(devices)
          .set({ pushToken: null })
          .where(and(eq(devices.pushToken, dto.pushToken), ne(devices.sessionId, user.sessionId)));
      }
      const [row] = await tx
        .insert(devices)
        .values({ userId: user.id, sessionId: user.sessionId, platform: dto.platform, pushToken: dto.pushToken ?? null, pollHash: sha256(secret) })
        .onConflictDoUpdate({
          target: devices.sessionId,
          set: { platform: dto.platform, pushToken: dto.pushToken ?? null, pollHash: sha256(secret), lastSeenAt: new Date() },
        })
        .returning({ id: devices.id });
      return row.id;
    });
    return { id, pollToken: `${id}.${secret}` };
  }

  async unregister(user: AuthUser): Promise<void> {
    await this.db.delete(devices).where(eq(devices.sessionId, user.sessionId));
  }

  /** Background check: { chats, orders } for a valid key of a live session; 401 otherwise. */
  async poll(header: string | undefined): Promise<PollResult> {
    const token = header?.startsWith('Device ') ? header.slice(7).trim() : '';
    const dot = token.indexOf('.');
    const id = token.slice(0, dot);
    const secret = token.slice(dot + 1);
    if (dot < 0 || !UUID.test(id) || !/^[\w-]{40,64}$/.test(secret)) throw errors.unauthorized();
    // Counted per phone, not per address: many phones share one address on mobile networks.
    if ((await this.limits.hit(`device-poll:${id}`, POLL_WINDOW_MS)) > POLLS_PER_HOUR) {
      throw new ApiError('too_many_requests', HttpStatus.TOO_MANY_REQUESTS, 'Too many checks', { retryAfterSeconds: 3600 });
    }
    const [row] = await this.db
      .select({ userId: devices.userId, role: users.role, pollHash: devices.pollHash })
      .from(devices)
      .innerJoin(sessions, eq(sessions.id, devices.sessionId))
      .innerJoin(users, eq(users.id, devices.userId))
      .where(and(eq(devices.id, id), isNull(sessions.revokedAt), gt(sessions.expiresAt, new Date()), eq(users.isBlocked, false)))
      .limit(1);
    const given = Buffer.from(sha256(secret), 'hex');
    const stored = Buffer.from(row?.pollHash ?? '00', 'hex');
    if (!row || given.length !== stored.length || !timingSafeEqual(given, stored)) throw errors.unauthorized();

    await this.db.update(devices).set({ lastSeenAt: new Date() }).where(eq(devices.id, id));
    const chats = await this.chat.unreadCount(row.userId, row.role);
    let waiting = 0;
    let subscription: PollResult['subscription'] = null;
    if (row.role === 'seller') {
      const shop = await this.usersService.shopOf(row.userId);
      if (shop) {
        const sub = subscriptionOf(shop, await this.platform.settingsRow());
        if (sub.state === 'ending' || sub.state === 'grace' || sub.state === 'expired') {
          subscription = { state: sub.state, daysLeft: sub.daysLeft, paidUntil: sub.paidUntil };
        }
        const [r] = await this.db
          .select({ n: sql<number>`count(*)::int` })
          .from(orders)
          .where(and(eq(orders.shopId, shop.id), eq(orders.status, 'new')));
        waiting = r.n;
      }
    }
    return { chats, orders: waiting, subscription, announcements: await this.broadcasts.unread(row.userId, row.role) };
  }

  /** Phones of sessions that ended no longer get anything. */
  async cleanup(): Promise<number> {
    const ended = this.db
      .select({ id: sessions.id })
      .from(sessions)
      .where(or(lt(sessions.expiresAt, new Date()), isNotNull(sessions.revokedAt)));
    const gone = await this.db.delete(devices).where(inArray(devices.sessionId, ended)).returning({ id: devices.id });
    return gone.length;
  }
}

@Controller('devices')
export class DevicesController {
  constructor(private readonly devicesService: DevicesService) {}

  @Put('current')
  @RateLimit({ name: 'device', limit: 30, windowMs: 3600_000 })
  register(@CurrentUser() user: AuthUser, @Body() dto: RegisterDeviceDto): Promise<Registered> {
    return this.devicesService.register(user, dto);
  }

  @Delete('current')
  @HttpCode(HttpStatus.NO_CONTENT)
  async unregister(@CurrentUser() user: AuthUser): Promise<void> {
    await this.devicesService.unregister(user);
  }

  /** The phone's background check (about every 15 minutes). Signed in by the device key, not a session token. */
  @Public()
  @Get('poll')
  poll(@Headers('authorization') authorization?: string): Promise<PollResult> {
    return this.devicesService.poll(authorization);
  }
}

/**
 * Public settings the app needs before sign-in. Nothing secret: these values are inside every APK anyway.
 * They are given out only while the server can really send pushes (a working key): otherwise phones
 * would rely on Firebase and switch off their own background check, and hear nothing at all.
 */
@Controller('config')
export class AppConfigController {
  constructor(
    @Inject(CONFIG) private readonly config: AppConfig,
    @Inject(PUSH_SENDER) private readonly sender: PushSender,
  ) {}

  @Public()
  @Get('push')
  @Header('Cache-Control', 'public, max-age=3600')
  push(): { firebase: FirebaseClientConfig | null } {
    return { firebase: this.sender.enabled ? this.config.push.firebaseClient : null };
  }
}
