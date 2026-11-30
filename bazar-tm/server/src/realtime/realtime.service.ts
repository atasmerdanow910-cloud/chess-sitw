import { Inject, Injectable, OnApplicationBootstrap, OnApplicationShutdown } from '@nestjs/common';
import { HttpAdapterHost } from '@nestjs/core';
import { and, eq, gt, inArray, isNull } from 'drizzle-orm';
import type { IncomingMessage, Server } from 'node:http';
import type { Duplex } from 'node:stream';
import { RawData, WebSocket, WebSocketServer } from 'ws';
import { TokensService } from '../auth/tokens.service';
import { CONFIG } from '../config/config.module';
import { AppConfig } from '../config/env';
import { DB, Db } from '../db/db.module';
import { sessions, users } from '../db/schema';

export const WS_PATH = '/api/v1/ws';

/** What the server tells a connected app. Each event is one JSON frame with a "t" (type) field. */
export type ServerEvent =
  | { t: 'ready' }
  | { t: 'pong' }
  /** A new message in one of the user's conversations (also the user's own, sent from another phone). */
  | { t: 'message'; conversationId: string; message: unknown }
  /** The other side's marks moved: messages up to deliveredSeq reached the phone, up to readSeq were read. */
  | { t: 'receipt'; conversationId: string; deliveredSeq: number; readSeq: number }
  /** The user read the conversation on another phone: clear its unread counter here too. */
  | { t: 'read'; conversationId: string; seq: number }
  | { t: 'typing'; conversationId: string }
  /** Something about the conversation itself changed (blocked, unblocked): load it again. */
  | { t: 'conversation'; conversationId: string }
  /** A shop's count of orders waiting for an answer changed. */
  | { t: 'orders'; waiting: number }
  /** One of the user's orders changed its status. */
  | { t: 'order'; id: string; number: number; status: string }
  /** The platform owner sent a message to all sellers or all buyers: the app counts it as new. */
  | { t: 'announcement'; audience: 'sellers' | 'buyers' };

/** What an app may send. Anything else closes the connection. */
export type ClientEventType = 'typing' | 'delivered';
type Handler = (userId: string, data: Record<string, unknown>) => Promise<void>;

/** Close codes the app understands: 4401 — get a fresh token and connect again; 4429 — slow down. */
export const CLOSE = { unauthorized: 4401, authTimeout: 4408, replaced: 4409, tooMany: 4429, badFrame: 4400 } as const;

interface Client {
  ws: WebSocket;
  userId: string | null;
  sessionId: string | null;
  alive: boolean;
  frames: number;
  windowStart: number;
  authTimer: NodeJS.Timeout | null;
}

const MAX_FRAME_BYTES = 4096;
const AUTH_TIMEOUT_MS = 10_000;
const HEARTBEAT_MS = 30_000;
const SESSION_CHECK_MS = 60_000;
/** An app sends a few frames a second at most (typing, acks); a flood is cut off. */
const FRAME_WINDOW_MS = 10_000;
const FRAMES_PER_WINDOW = 40;
const SOCKETS_PER_USER = 5;
/** A phone that does not read what we send (dead network) must not pile up memory on the server. */
const MAX_BUFFERED_BYTES = 1024 * 1024;

/**
 * Real-time channel to the app over a plain WebSocket at /api/v1/ws.
 *
 * Only events go through it; everything that changes data (sending a message, reading, blocking)
 * is an ordinary HTTP request with the usual sign-in, rights and limits checks. The socket is
 * signed in by the first frame {"t":"auth","token":"<access token>"} — not by the address, which
 * nginx would write to its log. Every minute the sessions behind open sockets are checked again:
 * signing out, "sign out everywhere" or a block closes the socket.
 */
@Injectable()
export class RealtimeService implements OnApplicationBootstrap, OnApplicationShutdown {
  private readonly wss = new WebSocketServer({ noServer: true, maxPayload: MAX_FRAME_BYTES, perMessageDeflate: false });
  private readonly clients = new Set<Client>();
  private readonly byUser = new Map<string, Set<Client>>();
  private readonly handlers = new Map<ClientEventType, Handler>();
  private server: Server | null = null;
  private timers: NodeJS.Timeout[] = [];

  constructor(
    private readonly adapterHost: HttpAdapterHost,
    private readonly tokens: TokensService,
    @Inject(DB) private readonly db: Db,
    @Inject(CONFIG) private readonly config: AppConfig,
  ) {}

  onApplicationBootstrap(): void {
    const server = this.adapterHost.httpAdapter?.getHttpServer() as Server | undefined;
    if (!server) return;
    this.server = server;
    server.on('upgrade', this.onUpgrade);
    this.timers = [setInterval(() => this.heartbeat(), HEARTBEAT_MS), setInterval(() => void this.checkSessions(), SESSION_CHECK_MS)];
    for (const t of this.timers) t.unref();
  }

  onApplicationShutdown(): void {
    for (const t of this.timers) clearInterval(t);
    this.server?.off('upgrade', this.onUpgrade);
    for (const c of this.clients) c.ws.close(1001, 'server restart');
    this.wss.close();
  }

  /** Chat and orders register what to do with frames from the app. */
  handle(type: ClientEventType, handler: Handler): void {
    this.handlers.set(type, handler);
  }

  /** Sends an event to every open connection of the user (all their phones). */
  send(userId: string | null | undefined, event: ServerEvent): void {
    if (!userId) return;
    const set = this.byUser.get(userId);
    if (!set) return;
    const data = JSON.stringify(event);
    for (const c of set) this.write(c, data);
  }

  /** Sends an event to every open connection (each app decides whether it is for it). */
  sendAll(event: ServerEvent): void {
    const data = JSON.stringify(event);
    for (const set of this.byUser.values()) for (const c of set) this.write(c, data);
  }

  /** True while the app is open on at least one of the user's phones: no push needed then. */
  isOnline(userId: string): boolean {
    return (this.byUser.get(userId)?.size ?? 0) > 0;
  }

  get connections(): number {
    return this.clients.size;
  }

  /** Session checks run every minute; tests and "sign out everywhere" can ask for one at once. */
  async checkSessions(): Promise<void> {
    const ids = [...new Set([...this.clients].map((c) => c.sessionId).filter((id): id is string => !!id))];
    if (ids.length === 0) return;
    const alive = new Set<string>();
    for (let i = 0; i < ids.length; i += 500) {
      const rows = await this.db
        .select({ id: sessions.id })
        .from(sessions)
        .innerJoin(users, eq(users.id, sessions.userId))
        .where(and(inArray(sessions.id, ids.slice(i, i + 500)), isNull(sessions.revokedAt), gt(sessions.expiresAt, new Date()), eq(users.isBlocked, false)));
      for (const r of rows) alive.add(r.id);
    }
    for (const c of this.clients) if (c.sessionId && !alive.has(c.sessionId)) c.ws.close(CLOSE.unauthorized, 'session ended');
  }

  private readonly onUpgrade = (req: IncomingMessage, socket: Duplex, head: Buffer): void => {
    const path = (req.url ?? '').split('?')[0];
    if (path !== WS_PATH) return refuse(socket, '404 Not Found');
    if (this.clients.size >= this.config.chat.maxSockets) return refuse(socket, '503 Service Unavailable');
    this.wss.handleUpgrade(req, socket, head, (ws) => this.onConnection(ws));
  };

  private onConnection(ws: WebSocket): void {
    const client: Client = { ws, userId: null, sessionId: null, alive: true, frames: 0, windowStart: Date.now(), authTimer: null };
    client.authTimer = setTimeout(() => {
      if (!client.userId) ws.close(CLOSE.authTimeout, 'sign in first');
    }, AUTH_TIMEOUT_MS);
    client.authTimer.unref();
    this.clients.add(client);
    ws.on('pong', () => (client.alive = true));
    ws.on('message', (data, isBinary) => void this.onFrame(client, data, isBinary));
    ws.on('close', () => this.forget(client));
    ws.on('error', () => ws.terminate());
  }

  private async onFrame(client: Client, data: RawData, isBinary: boolean): Promise<void> {
    const now = Date.now();
    if (now - client.windowStart > FRAME_WINDOW_MS) {
      client.windowStart = now;
      client.frames = 0;
    }
    if (++client.frames > FRAMES_PER_WINDOW) return client.ws.close(CLOSE.tooMany, 'too many frames');
    client.alive = true;

    let frame: Record<string, unknown>;
    try {
      if (isBinary) throw new Error('binary');
      const parsed: unknown = JSON.parse(data.toString());
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error('not an object');
      frame = parsed as Record<string, unknown>;
    } catch {
      return client.ws.close(CLOSE.badFrame, 'bad frame');
    }

    if (!client.userId) {
      if (frame.t !== 'auth' || typeof frame.token !== 'string' || frame.token.length > 2048) {
        return client.ws.close(CLOSE.unauthorized, 'sign in first');
      }
      return this.authenticate(client, frame.token);
    }
    if (frame.t === 'ping') return this.write(client, JSON.stringify({ t: 'pong' } satisfies ServerEvent));
    const handler = typeof frame.t === 'string' ? this.handlers.get(frame.t as ClientEventType) : undefined;
    if (!handler) return client.ws.close(CLOSE.badFrame, 'unknown frame');
    try {
      await handler(client.userId, frame);
    } catch {
      // A frame about someone else's conversation, or a database hiccup: ignored, the socket stays.
    }
  }

  private async authenticate(client: Client, token: string): Promise<void> {
    let userId: string;
    let sessionId: string;
    try {
      const claims = await this.tokens.verifyAccess(token);
      const [row] = await this.db
        .select({ revokedAt: sessions.revokedAt, expiresAt: sessions.expiresAt, isBlocked: users.isBlocked })
        .from(sessions)
        .innerJoin(users, eq(users.id, sessions.userId))
        .where(and(eq(sessions.id, claims.sessionId), eq(sessions.userId, claims.userId)))
        .limit(1);
      if (!row || row.revokedAt || row.expiresAt <= new Date() || row.isBlocked) throw new Error('session');
      userId = claims.userId;
      sessionId = claims.sessionId;
    } catch {
      return client.ws.close(CLOSE.unauthorized, 'unauthorized');
    }
    if (client.ws.readyState !== WebSocket.OPEN) return;
    if (client.authTimer) clearTimeout(client.authTimer);
    client.authTimer = null;
    client.userId = userId;
    client.sessionId = sessionId;

    let set = this.byUser.get(userId);
    if (!set) this.byUser.set(userId, (set = new Set()));
    set.add(client);
    // A handful of phones per account; the oldest connection makes room for a new one.
    if (set.size > SOCKETS_PER_USER) set.values().next().value?.ws.close(CLOSE.replaced, 'too many connections');
    this.write(client, JSON.stringify({ t: 'ready' } satisfies ServerEvent));
  }

  private write(client: Client, data: string): void {
    if (client.ws.readyState !== WebSocket.OPEN) return;
    if (client.ws.bufferedAmount > MAX_BUFFERED_BYTES) return client.ws.terminate();
    client.ws.send(data);
  }

  private heartbeat(): void {
    for (const c of this.clients) {
      if (!c.alive) {
        c.ws.terminate();
        continue;
      }
      c.alive = false;
      if (c.ws.readyState === WebSocket.OPEN) c.ws.ping();
    }
  }

  private forget(client: Client): void {
    if (client.authTimer) clearTimeout(client.authTimer);
    this.clients.delete(client);
    if (!client.userId) return;
    const set = this.byUser.get(client.userId);
    set?.delete(client);
    if (set?.size === 0) this.byUser.delete(client.userId);
  }
}

function refuse(socket: Duplex, status: string): void {
  socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
}
