import { CanActivate, ExecutionContext, HttpStatus, Inject, Injectable, SetMetadata } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { Request } from 'express';
import Redis from 'ioredis';
import { ApiError } from './api-error';
import type { AuthUser } from './auth-user';
import { CONFIG } from '../config/config.module';
import type { AppConfig } from '../config/env';

/** Counters with a time window. Memory for one server; Redis when several servers share the limits. */
export interface RateLimitStore {
  /** Counts one more hit and returns the number of hits in the current window. */
  hit(key: string, windowMs: number): Promise<number>;
  /** Hits in the current window without counting a new one. */
  peek(key: string): Promise<number>;
  reset(key: string): Promise<void>;
  close?(): Promise<void>;
}

export const RATE_LIMIT_STORE = Symbol('RATE_LIMIT_STORE');

/**
 * In-process counters. The number of keys is capped (each costs ~150 bytes): many different
 * visitors can't grow the map until a 512 MB server runs out of memory. When the cap is reached,
 * expired windows go first, then the oldest ones.
 */
export class MemoryRateLimitStore implements RateLimitStore {
  private readonly buckets = new Map<string, { count: number; resetAt: number }>();
  private hits = 0;

  constructor(private readonly maxKeys = 50_000) {}

  get size(): number {
    return this.buckets.size;
  }

  async hit(key: string, windowMs: number): Promise<number> {
    const now = Date.now();
    if (++this.hits % 1000 === 0 || this.buckets.size >= this.maxKeys) this.sweep(now);
    const bucket = this.buckets.get(key);
    if (!bucket || bucket.resetAt <= now) {
      this.buckets.set(key, { count: 1, resetAt: now + windowMs });
      return 1;
    }
    bucket.count += 1;
    return bucket.count;
  }

  async peek(key: string): Promise<number> {
    const bucket = this.buckets.get(key);
    return bucket && bucket.resetAt > Date.now() ? bucket.count : 0;
  }

  async reset(key: string): Promise<void> {
    this.buckets.delete(key);
  }

  private sweep(now: number): void {
    for (const [key, bucket] of this.buckets) if (bucket.resetAt <= now) this.buckets.delete(key);
    if (this.buckets.size < this.maxKeys) return;
    // Still full of live windows: forget the oldest tenth (a Map iterates in insertion order).
    let excess = this.buckets.size - Math.floor(this.maxKeys * 0.9);
    for (const key of this.buckets.keys()) {
      if (excess-- <= 0) break;
      this.buckets.delete(key);
    }
  }
}

export class RedisRateLimitStore implements RateLimitStore {
  constructor(private readonly redis: Redis) {}

  async hit(key: string, windowMs: number): Promise<number> {
    const k = `rl:${key}`;
    // INCR and set the expiry only when the window starts (PEXPIRE ... NX), in one round trip.
    const result = await this.redis.multi().incr(k).pexpire(k, windowMs, 'NX').exec();
    return Number(result?.[0]?.[1] ?? 1);
  }

  async peek(key: string): Promise<number> {
    return Number((await this.redis.get(`rl:${key}`)) ?? 0);
  }

  async reset(key: string): Promise<void> {
    await this.redis.del(`rl:${key}`);
  }

  async close(): Promise<void> {
    await this.redis.quit();
  }
}

export interface RateLimitRule {
  /** Bucket name, e.g. "auth". */
  name: string;
  limit: number;
  windowMs: number;
}

const RATE_LIMIT_KEY = 'bazar:rate-limit';
const GLOBAL_WINDOW_MS = 60_000;

/**
 * Limits requests per client IP (and per user when signed in). Mobile networks share IPs, so limits
 * are generous. Several rules make a short burst limit and a longer daily one.
 */
export const RateLimit = (...rules: RateLimitRule[]) => SetMetadata(RATE_LIMIT_KEY, rules);

/** Requests from the server itself (nginx and systemd health probes) never count against limits. */
function isLoopback(ip: string | undefined): boolean {
  return ip === '127.0.0.1' || ip === '::1' || ip === '::ffff:127.0.0.1';
}

/**
 * Two layers:
 *  - a baseline cap on EVERY route (even those with no rule), so one source cannot flood a cheap
 *    public endpoint and exhaust the database pool;
 *  - the stricter per-route rule where one is declared (login, uploads, …).
 * Both are keyed per signed-in user, or per IP for anonymous requests. Local probes are exempt.
 */
@Injectable()
export class RateLimitGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    @Inject(RATE_LIMIT_STORE) private readonly store: RateLimitStore,
    @Inject(CONFIG) private readonly config: AppConfig,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const req = context.switchToHttp().getRequest<Request & { user?: AuthUser }>();
    const who = req.user ? `u:${req.user.id}` : `ip:${req.ip ?? 'unknown'}`;

    if (!isLoopback(req.ip)) {
      const count = await this.store.hit(`global:${who}`, GLOBAL_WINDOW_MS);
      if (count > this.config.rateLimit.globalPerMinute) this.tooMany(GLOBAL_WINDOW_MS);
    }

    const rules = this.reflector.getAllAndOverride<RateLimitRule[] | undefined>(RATE_LIMIT_KEY, [context.getHandler(), context.getClass()]) ?? [];
    for (const rule of rules) {
      const count = await this.store.hit(`${rule.name}:${who}`, rule.windowMs);
      if (count > rule.limit) this.tooMany(rule.windowMs);
    }
    return true;
  }

  private tooMany(windowMs: number): never {
    throw new ApiError('too_many_requests', HttpStatus.TOO_MANY_REQUESTS, 'Too many requests, try again later', {
      retryAfterSeconds: Math.ceil(windowMs / 1000),
    });
  }
}
