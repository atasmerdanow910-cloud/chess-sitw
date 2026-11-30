import { Body, Controller, Get, HttpCode, HttpStatus, Inject, Injectable, Logger, Post } from '@nestjs/common';
import { IsIn, IsString, Length, Matches } from 'class-validator';
import { and, count, desc, eq, gt, gte, inArray, sql } from 'drizzle-orm';
import { AuditService } from '../audit/audit.service';
import { ApiError } from '../common/api-error';
import { AuthUser, CurrentUser, Roles } from '../common/auth-user';
import { MULTILINE, PRINTABLE, Trim } from '../common/validation';
import { DB, Db } from '../db/db.module';
import { BroadcastRow, broadcasts, users } from '../db/schema';
import { PushService } from '../push/push.service';
import { RealtimeService } from '../realtime/realtime.service';

const HOUR_MS = 3600_000;
/** Once a day at most for each group (owner's decision 3a of day 8). */
const GAP_MS = 24 * HOUR_MS;
/** Older messages are not shown in the app any more. */
const SHOWN_DAYS = 90;

export type Audience = 'sellers' | 'buyers';
const ROLE: Record<Audience, 'seller' | 'buyer'> = { sellers: 'seller', buyers: 'buyer' };

export class BroadcastDto {
  @IsIn(['sellers', 'buyers'])
  audience!: Audience;

  @Trim()
  @IsString()
  @Length(1, 80)
  @Matches(PRINTABLE)
  title!: string;

  @Trim()
  @IsString()
  @Length(1, 1000)
  @Matches(MULTILINE)
  body!: string;
}

export interface AnnouncementView {
  id: string;
  title: string;
  body: string;
  createdAt: string;
  /** Not seen by this user yet. */
  isNew: boolean;
}

export interface BroadcastView {
  id: string;
  audience: Audience;
  title: string;
  body: string;
  createdAt: string;
  /** Accounts it was for, and phones a push reached. */
  recipients: number;
  pushed: number;
}

/**
 * The owner's messages to all sellers or all buyers (spec, section 4: "рассылки"): a push where
 * Google works, and in the app for everyone ("Сообщения площадки"), once a day at most for each
 * group. The text is the owner's own public announcement, so unlike chat it may go in the push.
 */
@Injectable()
export class BroadcastsService {
  private readonly log = new Logger('Broadcasts');

  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly push: PushService,
    private readonly realtime: RealtimeService,
    private readonly audit: AuditService,
  ) {}

  async send(owner: AuthUser, dto: BroadcastDto): Promise<BroadcastView> {
    const next = await this.nextAllowed(dto.audience);
    if (next && next > new Date()) {
      throw new ApiError('broadcast_too_soon', HttpStatus.TOO_MANY_REQUESTS, 'One message a day for each group', {
        retryAfterSeconds: Math.ceil((next.getTime() - Date.now()) / 1000),
        nextAt: next.toISOString(),
      });
    }
    const role = ROLE[dto.audience];
    const [{ n }] = await this.db
      .select({ n: count() })
      .from(users)
      .where(and(eq(users.role, role), eq(users.isBlocked, false)));
    const [row] = await this.db
      .insert(broadcasts)
      .values({ audience: dto.audience, title: dto.title, body: dto.body, createdBy: owner.id, recipients: n })
      .returning();
    await this.audit.log(owner.id, 'broadcast.send', 'broadcast', row.id, { audience: dto.audience, recipients: n });
    // Open apps learn at once; closed ones get a push (in the background: thousands of phones take a while).
    this.realtime.sendAll({ t: 'announcement', audience: dto.audience });
    void this.deliver(row, role);
    return this.view(row);
  }

  /** Waits for the pushes (tests). */
  async deliver(row: BroadcastRow, role: 'seller' | 'buyer'): Promise<number> {
    try {
      const body = row.body.length > 150 ? `${row.body.slice(0, 147)}…` : row.body;
      const pushed = await this.push.toRole(role, () => ({ title: row.title, body }), { type: 'announcements' }, `broadcast:${row.id}`);
      await this.db.update(broadcasts).set({ pushed }).where(eq(broadcasts.id, row.id));
      return pushed;
    } catch (error) {
      this.log.warn(`Broadcast push failed: ${(error as Error).message}`);
      return 0;
    }
  }

  async history(): Promise<{ items: BroadcastView[]; audiences: Record<Audience, { accounts: number; nextAt: string | null }> }> {
    const rows = await this.db.select().from(broadcasts).orderBy(desc(broadcasts.createdAt)).limit(100);
    const accounts = await this.db
      .select({ role: users.role, n: count() })
      .from(users)
      .where(and(inArray(users.role, ['seller', 'buyer']), eq(users.isBlocked, false)))
      .groupBy(users.role);
    const audience = async (a: Audience) => {
      const next = await this.nextAllowed(a);
      return { accounts: accounts.find((r) => r.role === ROLE[a])?.n ?? 0, nextAt: next && next > new Date() ? next.toISOString() : null };
    };
    return { items: rows.map((r) => this.view(r)), audiences: { sellers: await audience('sellers'), buyers: await audience('buyers') } };
  }

  /** The messages for this user's group from the last 90 days, newest first, with what is new. */
  async forUser(user: AuthUser): Promise<{ items: AnnouncementView[]; unread: number }> {
    const audiences = this.audiencesOf(user.role);
    if (audiences.length === 0) return { items: [], unread: 0 };
    const seenAt = await this.seenAt(user.id);
    const rows = await this.db
      .select()
      .from(broadcasts)
      .where(and(inArray(broadcasts.audience, audiences), gte(broadcasts.createdAt, new Date(Date.now() - SHOWN_DAYS * 24 * HOUR_MS))))
      .orderBy(desc(broadcasts.createdAt))
      .limit(30);
    const items = rows.map((r) => ({ id: r.id, title: r.title, body: r.body, createdAt: r.createdAt.toISOString(), isNew: r.createdAt > seenAt }));
    return { items, unread: items.filter((i) => i.isNew).length };
  }

  async unread(userId: string, role: string): Promise<number> {
    const audiences = this.audiencesOf(role);
    if (audiences.length === 0) return 0;
    const seenAt = await this.seenAt(userId);
    const [{ n }] = await this.db
      .select({ n: count() })
      .from(broadcasts)
      .where(and(inArray(broadcasts.audience, audiences), gt(broadcasts.createdAt, seenAt)));
    return n;
  }

  async markSeen(userId: string): Promise<void> {
    await this.db.update(users).set({ broadcastsSeenAt: sql`now()` }).where(eq(users.id, userId));
  }

  private audiencesOf(role: string): Audience[] {
    if (role === 'seller') return ['sellers'];
    if (role === 'buyer') return ['buyers'];
    // The owner sees everything that was sent.
    return role === 'owner' ? ['sellers', 'buyers'] : [];
  }

  /** New for the user: after they last opened the messages, and never older than their account. */
  private async seenAt(userId: string): Promise<Date> {
    const [row] = await this.db.select({ seen: users.broadcastsSeenAt, created: users.createdAt }).from(users).where(eq(users.id, userId)).limit(1);
    return row?.seen ?? row?.created ?? new Date();
  }

  private async nextAllowed(audience: Audience): Promise<Date | null> {
    const [last] = await this.db
      .select({ at: broadcasts.createdAt })
      .from(broadcasts)
      .where(eq(broadcasts.audience, audience))
      .orderBy(desc(broadcasts.createdAt))
      .limit(1);
    return last ? new Date(last.at.getTime() + GAP_MS) : null;
  }

  private view(r: BroadcastRow): BroadcastView {
    return {
      id: r.id,
      audience: r.audience,
      title: r.title,
      body: r.body,
      createdAt: r.createdAt.toISOString(),
      recipients: r.recipients,
      pushed: r.pushed,
    };
  }
}

/** "Сообщения площадки" in the app: the owner's messages for the user's group. */
@Controller('announcements')
export class AnnouncementsController {
  constructor(private readonly service: BroadcastsService) {}

  @Get()
  list(@CurrentUser() user: AuthUser) {
    return this.service.forUser(user);
  }

  @Get('unread')
  async unread(@CurrentUser() user: AuthUser): Promise<{ count: number }> {
    return { count: await this.service.unread(user.id, user.role) };
  }

  /** The user opened the list: everything up to now is seen. */
  @Post('seen')
  @HttpCode(HttpStatus.NO_CONTENT)
  async seen(@CurrentUser() user: AuthUser): Promise<void> {
    await this.service.markSeen(user.id);
  }
}

@Controller('admin/broadcasts')
@Roles('owner')
export class AdminBroadcastsController {
  constructor(private readonly service: BroadcastsService) {}

  @Get()
  history() {
    return this.service.history();
  }

  @Post()
  send(@CurrentUser() owner: AuthUser, @Body() dto: BroadcastDto): Promise<BroadcastView> {
    return this.service.send(owner, dto);
  }
}
