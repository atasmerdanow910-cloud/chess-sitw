import { Inject, Injectable, Logger } from '@nestjs/common';
import { and, eq, gt, inArray, isNotNull, isNull } from 'drizzle-orm';
import { importPKCS8, SignJWT } from 'jose';
import { readFileSync } from 'node:fs';
import { AppConfig } from '../config/env';
import { DB, Db } from '../db/db.module';
import { devices, sessions, users } from '../db/schema';
import { RealtimeService } from '../realtime/realtime.service';

/** A notification as the phone shows it. There is never message text in it (see PushService). */
export interface PushMessage {
  title: string;
  body: string;
  /** Tells the app what to open on tap: a conversation or an order. Ids only. */
  data: Record<string, string>;
  /** Notifications with the same key replace each other on the phone (one per conversation). */
  collapseKey: string;
}

export type SendResult = 'ok' | 'invalid_token' | 'error';

/** Delivers one notification to one phone. Firebase in production, a fake in tests, nothing when not set up. */
export interface PushSender {
  readonly enabled: boolean;
  send(token: string, message: PushMessage): Promise<SendResult>;
}

export const PUSH_SENDER = Symbol('PUSH_SENDER');

export class NoPushSender implements PushSender {
  readonly enabled = false;

  async send(): Promise<SendResult> {
    return 'error';
  }
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
  private_key_id?: string;
  token_uri?: string;
}

/**
 * Firebase Cloud Messaging, HTTP v1 API, without the heavy Firebase SDK: the server signs a short
 * JWT with the service-account key, swaps it for an access token (kept ~55 minutes) and posts the
 * message. The key file stays on the server only (see docs/PUSH.md); it is never in git.
 */
export class FcmSender implements PushSender {
  readonly enabled = true;
  private readonly account: ServiceAccount;
  private access: { token: string; until: number } | null = null;

  constructor(
    keyFile: string,
    private readonly fetchFn: typeof fetch = fetch,
  ) {
    const parsed = JSON.parse(readFileSync(keyFile, 'utf8')) as Partial<ServiceAccount> & { type?: string };
    if (parsed.type !== 'service_account' || !parsed.project_id || !parsed.client_email || !parsed.private_key) {
      throw new Error('FCM_KEY_FILE is not a Firebase service-account key (type "service_account")');
    }
    this.account = parsed as ServiceAccount;
  }

  get projectId(): string {
    return this.account.project_id;
  }

  async send(token: string, message: PushMessage): Promise<SendResult> {
    let access: string;
    try {
      access = await this.accessToken();
    } catch {
      return 'error';
    }
    const res = await this.fetchFn(`https://fcm.googleapis.com/v1/projects/${encodeURIComponent(this.account.project_id)}/messages:send`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${access}`, 'Content-Type': 'application/json' },
      signal: AbortSignal.timeout(10_000),
      body: JSON.stringify({
        message: {
          token,
          notification: { title: message.title, body: message.body },
          data: message.data,
          android: {
            priority: 'HIGH',
            ttl: '86400s',
            collapse_key: message.collapseKey,
            notification: { tag: message.collapseKey, channel_id: 'bazar_main' },
          },
          apns: { payload: { aps: { 'thread-id': message.collapseKey } } },
        },
      }),
    }).catch(() => null);
    if (!res) return 'error';
    if (res.ok) return 'ok';
    if (res.status === 401) this.access = null;
    const text = await res.text().catch(() => '');
    // The phone uninstalled the app, or the token belongs to another Firebase project.
    if (res.status === 404 || /UNREGISTERED|SENDER_ID_MISMATCH|registration token/i.test(text)) return 'invalid_token';
    return 'error';
  }

  private async accessToken(): Promise<string> {
    if (this.access && this.access.until > Date.now()) return this.access.token;
    const tokenUri = this.account.token_uri ?? 'https://oauth2.googleapis.com/token';
    const assertion = await new SignJWT({ scope: 'https://www.googleapis.com/auth/firebase.messaging' })
      .setProtectedHeader({ alg: 'RS256', typ: 'JWT', ...(this.account.private_key_id && { kid: this.account.private_key_id }) })
      .setIssuer(this.account.client_email)
      .setSubject(this.account.client_email)
      .setAudience(tokenUri)
      .setIssuedAt()
      .setExpirationTime('1h')
      .sign(await importPKCS8(this.account.private_key, 'RS256'));
    const res = await this.fetchFn(tokenUri, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }).toString(),
      signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) throw new Error(`Google token endpoint answered ${res.status}`);
    const json = (await res.json()) as { access_token: string; expires_in?: number };
    this.access = { token: json.access_token, until: Date.now() + Math.max(60, (json.expires_in ?? 3600) - 300) * 1000 };
    return json.access_token;
  }
}

export function createPushSender(config: AppConfig): PushSender {
  const log = new Logger('Push');
  if (!config.push.fcmKeyFile) {
    log.log('Push notifications: off (no FCM_KEY_FILE). Phones check for news themselves in the background.');
    return new NoPushSender();
  }
  try {
    const sender = new FcmSender(config.push.fcmKeyFile);
    log.log(`Push notifications: Firebase project ${sender.projectId}`);
    return sender;
  } catch (error) {
    // A broken key must not stop the shop: the server runs, phones check for news themselves.
    log.error(`Push notifications: off, the key file can't be used (${(error as Error).message})`);
    return new NoPushSender();
  }
}

type Lang = 'ru' | 'tk';
const STATUS: Record<Lang, Record<string, string>> = {
  ru: { confirmed: 'Магазин подтвердил заказ', shipping: 'Заказ в пути', delivered: 'Заказ выдан', cancelled: 'Магазин отменил заказ' },
  tk: { confirmed: 'Dükan sargydy tassyklady', shipping: 'Sargyt ýolda', delivered: 'Sargyt gowşuryldy', cancelled: 'Dükan sargydy ýatyrdy' },
};

/** Push texts in the language the user chose in the app. Names of buyers and message texts never go to Google. */
export const pushTexts = {
  chatToBuyer: (lang: Lang, shopName: string) => ({ title: shopName, body: lang === 'tk' ? 'Täze hat' : 'Новое сообщение' }),
  chatToShop: (lang: Lang) =>
    lang === 'tk' ? { title: 'Täze hat', body: 'Alyjy jogabyňyza garaşýar' } : { title: 'Новое сообщение', body: 'Покупатель ждёт ответа' },
  newOrder: (lang: Lang, n: number) =>
    lang === 'tk'
      ? { title: `Täze sargyt № ${n}`, body: 'Ony söwdagäriň panelinde tassyklaň' }
      : { title: `Новый заказ № ${n}`, body: 'Подтвердите его в панели торговца' },
  orderStatus: (lang: Lang, n: number, status: string) => ({ title: lang === 'tk' ? `Sargyt № ${n}` : `Заказ № ${n}`, body: STATUS[lang][status] ?? '' }),
  cancelledByBuyer: (lang: Lang, n: number) =>
    lang === 'tk' ? { title: `Sargyt № ${n} ýatyryldy`, body: 'Alyjy sargydy ýatyrdy' } : { title: `Заказ № ${n} отменён`, body: 'Покупатель отменил заказ' },
  /** Reminders about paying for the shop (spec, section 4: five days before the end). */
  subscriptionEnding: (lang: Lang, days: number) =>
    lang === 'tk'
      ? { title: `Abuna ${days} günden gutarýar`, body: 'Dükan katalogda galar ýaly abunany töläň' }
      : { title: `Подписка закончится через ${ruDays(days)}`, body: 'Оплатите, чтобы магазин оставался в каталоге' },
  subscriptionGrace: (lang: Lang, days: number) =>
    lang === 'tk'
      ? { title: 'Abuna gutardy', body: `Dükan ${days} günden katalogdan gizlener — abunany töläň` }
      : { title: 'Подписка закончилась', body: `Через ${ruDays(days)} магазин скроется из каталога — оплатите подписку` },
  subscriptionHidden: (lang: Lang) =>
    lang === 'tk'
      ? { title: 'Dükan katalogdan gizlendi', body: 'Abunany töläň — harytlar we sargytlar saklanýar' }
      : { title: 'Магазин скрыт из каталога', body: 'Оплатите подписку — товары и заказы сохранены' },
  newReview: (lang: Lang, stars: number, n: number) =>
    lang === 'tk'
      ? { title: `Täze syn: ${'★'.repeat(stars)}${'☆'.repeat(5 - stars)}`, body: `Sargyt № ${n}. Jogap beriň — alyjylar muny görýär` }
      : { title: `Новый отзыв: ${'★'.repeat(stars)}${'☆'.repeat(5 - stars)}`, body: `Заказ № ${n}. Ответьте — покупатели это видят` },
  reviewReply: (lang: Lang, shopName: string) =>
    lang === 'tk' ? { title: shopName, body: 'Dükan synyňyza jogap berdi' } : { title: shopName, body: 'Магазин ответил на ваш отзыв' },
  productHidden: (lang: Lang) =>
    lang === 'tk'
      ? { title: 'Haryt gizlendi', body: 'Meýdançanyň eýesi şikaýat sebäpli harydy gizledi. Sebäbini paneliňizde görüň' }
      : { title: 'Товар скрыт', body: 'Владелец площадки скрыл товар после жалобы. Причина — в вашей панели' },
};

/** "1 день", "2 дня", "5 дней". */
export function ruDays(n: number): string {
  const tens = n % 100;
  const ones = n % 10;
  if (tens >= 11 && tens <= 14) return `${n} дней`;
  if (ones === 1) return `${n} день`;
  if (ones >= 2 && ones <= 4) return `${n} дня`;
  return `${n} дней`;
}

const THROTTLE_MS = 15_000;

/**
 * Sends push notifications to a user's phones — only when the app is not open on any of them
 * (an open app gets the event over the WebSocket at once). Several messages in a row make one
 * notification: the same conversation is not pushed again for 15 seconds, and the phone replaces
 * the previous notification of that conversation instead of stacking them.
 *
 * Privacy: the notification passes through Google's servers, so it carries no message text and
 * no buyer names — just "new message" and the shop's public name.
 */
@Injectable()
export class PushService {
  private readonly log = new Logger('Push');
  private readonly recent = new Map<string, number>();

  constructor(
    @Inject(PUSH_SENDER) private readonly sender: PushSender,
    @Inject(DB) private readonly db: Db,
    private readonly realtime: RealtimeService,
  ) {}

  get enabled(): boolean {
    return this.sender.enabled;
  }

  /** Fire and forget: a request never waits for Google, and a failed push never fails it. */
  notify(userId: string | null | undefined, build: (lang: Lang) => Omit<PushMessage, 'collapseKey' | 'data'>, data: Record<string, string>, collapseKey: string): void {
    if (!userId || !this.sender.enabled || this.realtime.isOnline(userId)) return;
    const key = `${userId}:${collapseKey}`;
    const now = Date.now();
    if ((this.recent.get(key) ?? 0) > now) return;
    this.recent.set(key, now + THROTTLE_MS);
    if (this.recent.size > 10_000) for (const [k, until] of this.recent) if (until <= now) this.recent.delete(k);
    void this.deliver(userId, build, data, collapseKey).catch((error: Error) => this.log.warn(`push failed: ${error.message}`));
  }

  /** Forgets which conversations were pushed recently (tests, which can't wait 15 seconds). */
  resetThrottle(): void {
    this.recent.clear();
  }

  /**
   * The owner's message to everyone of a role: every live phone of theirs with a push token, a few
   * at a time. Returns how many phones Google accepted it for.
   */
  async toRole(role: 'seller' | 'buyer', build: (lang: Lang) => Omit<PushMessage, 'collapseKey' | 'data'>, data: Record<string, string>, collapseKey: string): Promise<number> {
    if (!this.sender.enabled) return 0;
    const rows = await this.db
      .select({ id: devices.id, token: devices.pushToken, locale: users.locale })
      .from(devices)
      .innerJoin(sessions, eq(sessions.id, devices.sessionId))
      .innerJoin(users, eq(users.id, devices.userId))
      .where(and(eq(users.role, role), isNotNull(devices.pushToken), isNull(sessions.revokedAt), gt(sessions.expiresAt, new Date()), eq(users.isBlocked, false)));
    let sent = 0;
    const dead: string[] = [];
    for (let i = 0; i < rows.length; i += 4) {
      const results = await Promise.all(
        rows.slice(i, i + 4).map(async (row) => ({ row, result: await this.sender.send(row.token!, { ...build(row.locale === 'tk' ? 'tk' : 'ru'), data, collapseKey }) })),
      );
      for (const { row, result } of results) {
        if (result === 'ok') sent += 1;
        if (result === 'invalid_token') dead.push(row.id);
      }
    }
    if (dead.length) await this.db.update(devices).set({ pushToken: null }).where(inArray(devices.id, dead));
    return sent;
  }

  /** Waits for the delivery (tests). */
  async deliver(userId: string, build: (lang: Lang) => Omit<PushMessage, 'collapseKey' | 'data'>, data: Record<string, string>, collapseKey: string): Promise<number> {
    const rows = await this.db
      .select({ id: devices.id, token: devices.pushToken, locale: users.locale })
      .from(devices)
      .innerJoin(sessions, eq(sessions.id, devices.sessionId))
      .innerJoin(users, eq(users.id, devices.userId))
      .where(and(eq(devices.userId, userId), isNotNull(devices.pushToken), isNull(sessions.revokedAt), gt(sessions.expiresAt, new Date()), eq(users.isBlocked, false)));
    let sent = 0;
    const dead: string[] = [];
    for (const row of rows) {
      const lang: Lang = row.locale === 'tk' ? 'tk' : 'ru';
      const result = await this.sender.send(row.token!, { ...build(lang), data, collapseKey });
      if (result === 'ok') sent += 1;
      if (result === 'invalid_token') dead.push(row.id);
    }
    if (dead.length) await this.db.update(devices).set({ pushToken: null }).where(inArray(devices.id, dead));
    return sent;
  }
}
