import { createParamDecorator, ExecutionContext, Inject, Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { and, desc, eq, lt, sql } from 'drizzle-orm';
import type { Request } from 'express';
import { AuditService } from '../audit/audit.service';
import { DB, Db } from '../db/db.module';
import { loginEvents, sessions } from '../db/schema';

/** Where a request came from: the person's address and port (nginx passes them on) and their app. */
export interface ClientInfo {
  ip: string;
  port: number | null;
  device: string;
}

const LOOPBACK = new Set(['127.0.0.1', '::1', '::ffff:127.0.0.1']);

export function clientOf(req: Request): ClientInfo {
  // The server listens on 127.0.0.1 behind nginx: the port header is believed only from there.
  const viaProxy = LOOPBACK.has(req.socket?.remoteAddress ?? '');
  const raw = viaProxy && req.headers['x-client-port'] !== undefined ? Number(req.headers['x-client-port']) : req.socket?.remotePort;
  const port = typeof raw === 'number' && Number.isInteger(raw) && raw > 0 && raw < 65536 ? raw : null;
  const device = String(req.headers['x-app'] ?? req.headers['user-agent'] ?? '')
    // Drop control characters so a crafted header cannot inject newlines into the log view.
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u001f\u007f]/g, '')
    .slice(0, 120);
  return { ip: (req.ip ?? '').replace(/^::ffff:/, '').slice(0, 64), port, device };
}

/** The request's client, for the IP log. */
export const Client = createParamDecorator((_: unknown, ctx: ExecutionContext): ClientInfo => clientOf(ctx.switchToHttp().getRequest<Request>()));

export type IpEventKind = 'register' | 'login' | 'google' | 'refresh' | 'order';

export interface IpEventView {
  kind: IpEventKind;
  ip: string;
  /** With mobile internet many phones share one address: the police need the port and the time too. */
  port: number | null;
  device: string;
  note: string;
  at: string;
}

const KEEP_DAYS = 365;

/**
 * Where people registered, signed in and ordered from (day 10, the owner's decision), for a police
 * request about fraud. Kept 12 months; only the owner sees it, and every look is written to the audit
 * log. The privacy policy must mention it (docs/LEGAL_TODO.md).
 */
@Injectable()
export class IpLogService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger('IpLog');
  private timer: NodeJS.Timeout | null = null;

  constructor(
    @Inject(DB) private readonly db: Db,
    private readonly audit: AuditService,
  ) {}

  onModuleInit(): void {
    this.timer = setInterval(() => void this.cleanup(), 6 * 3600_000);
    this.timer.unref();
  }

  onModuleDestroy(): void {
    if (this.timer) clearInterval(this.timer);
  }

  /** Writes one event; never fails the request it belongs to. */
  async record(userId: string, kind: IpEventKind, client: ClientInfo, note = ''): Promise<void> {
    try {
      await this.db.insert(loginEvents).values({ userId, kind, ip: client.ip || '?', port: client.port, device: client.device, note });
    } catch (e) {
      this.logger.warn(`IP log not written: ${(e as Error).message}`);
    }
  }

  /** A token refresh is written only when the address changed: every 15 minutes would be noise. */
  async recordRefresh(userId: string, sessionId: string, client: ClientInfo): Promise<void> {
    try {
      const changed = await this.db
        .update(sessions)
        .set({ lastIp: client.ip })
        .where(and(eq(sessions.id, sessionId), sql`${sessions.lastIp} IS DISTINCT FROM ${client.ip}`))
        .returning({ id: sessions.id });
      if (changed.length) await this.record(userId, 'refresh', client);
    } catch (e) {
      this.logger.warn(`IP log not written: ${(e as Error).message}`);
    }
  }

  /** The owner's look at one person's addresses, newest first (written to the audit log). */
  async list(ownerId: string, userId: string): Promise<{ items: IpEventView[] }> {
    const rows = await this.db.select().from(loginEvents).where(eq(loginEvents.userId, userId)).orderBy(desc(loginEvents.createdAt)).limit(300);
    await this.audit.log(ownerId, 'user.ips.view', 'user', userId);
    return {
      items: rows.map((r) => ({ kind: r.kind as IpEventKind, ip: r.ip, port: r.port, device: r.device, note: r.note, at: r.createdAt.toISOString() })),
    };
  }

  async cleanup(): Promise<void> {
    await this.db.delete(loginEvents).where(lt(loginEvents.createdAt, new Date(Date.now() - KEEP_DAYS * 24 * 3600_000)));
  }
}
