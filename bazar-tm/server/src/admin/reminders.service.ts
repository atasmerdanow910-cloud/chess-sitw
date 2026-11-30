import { Inject, Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { and, eq, gt, isNotNull, isNull, lt, lte, or } from 'drizzle-orm';
import { CONFIG } from '../config/config.module';
import { AppConfig } from '../config/env';
import { DB, Db } from '../db/db.module';
import { shops } from '../db/schema';
import { PushMessage, pushTexts, PushService } from '../push/push.service';
import { PlatformService, subscriptionOf } from './platform.service';

const HOUR_MS = 3600_000;
const DAY_MS = 24 * HOUR_MS;
/** Turkmenistan time (UTC+5, no summer time): reminders only in the daytime, 9:00 to 21:00. */
const ASHGABAT_OFFSET_HOURS = 5;

type Lang = 'ru' | 'tk';

/**
 * Reminds sellers to pay (spec, section 4: "напоминание за 5 дней до окончания"): once a day in
 * the last days of the paid period, every day of the grace period, and once after the shop was
 * hidden. Sent by push where Google works; phones without it learn the same from their
 * background check (GET /devices/poll), and the seller panel shows it on top in any case.
 */
@Injectable()
export class RemindersService implements OnModuleInit, OnModuleDestroy {
  private readonly log = new Logger('Reminders');
  private timer?: NodeJS.Timeout;

  constructor(
    @Inject(DB) private readonly db: Db,
    @Inject(CONFIG) private readonly config: AppConfig,
    private readonly platform: PlatformService,
    private readonly push: PushService,
  ) {}

  onModuleInit(): void {
    // Tests call run() with their own clock.
    if (this.config.nodeEnv === 'test') return;
    this.timer = setTimeout(() => void this.loop(), 2 * 60_000);
    this.timer.unref();
  }

  onModuleDestroy(): void {
    if (this.timer) clearTimeout(this.timer);
  }

  /** Sends the reminders due at [now]; returns how many phones got one. */
  async run(now = new Date()): Promise<number> {
    if (!this.push.enabled) return 0;
    const hour = (now.getUTCHours() + ASHGABAT_OFFSET_HOURS) % 24;
    if (hour < 9 || hour >= 21) return 0;

    const settings = await this.platform.settingsRow();
    const at = (days: number) => new Date(now.getTime() + days * DAY_MS);
    const due = await this.db
      .select({ id: shops.id, ownerUserId: shops.ownerUserId, status: shops.status, subscriptionUntil: shops.subscriptionUntil, remindedAt: shops.remindedAt })
      .from(shops)
      .where(
        and(
          eq(shops.status, 'active'),
          isNotNull(shops.ownerUserId),
          lte(shops.subscriptionUntil, at(settings.reminderDays)),
          // A week after hiding the shop the reminders stop: the owner talks to the trader in person.
          gt(shops.subscriptionUntil, at(-(settings.graceDays + 7))),
          or(isNull(shops.remindedAt), lt(shops.remindedAt, new Date(now.getTime() - 20 * HOUR_MS))),
        ),
      )
      .limit(500);

    let sent = 0;
    for (const shop of due) {
      const sub = subscriptionOf(shop, settings, now);
      let build: ((lang: Lang) => Omit<PushMessage, 'collapseKey' | 'data'>) | null = null;
      if (sub.state === 'ending') build = (lang) => pushTexts.subscriptionEnding(lang, Math.max(1, sub.daysLeft ?? 1));
      if (sub.state === 'grace') build = (lang) => pushTexts.subscriptionGrace(lang, Math.max(1, sub.daysLeft ?? 1));
      // Once after hiding: not again when already reminded since the shop was hidden.
      if (sub.state === 'expired' && !(shop.remindedAt && sub.hiddenFrom && shop.remindedAt >= new Date(sub.hiddenFrom))) {
        build = (lang) => pushTexts.subscriptionHidden(lang);
      }
      if (!build) continue;
      // Marked first: a failure half-way must not send the same reminder again and again.
      await this.db.update(shops).set({ remindedAt: now }).where(eq(shops.id, shop.id));
      sent += await this.push.deliver(shop.ownerUserId!, build, { type: 'seller' }, 'subscription').catch(() => 0);
    }
    return sent;
  }

  private async loop(): Promise<void> {
    try {
      const sent = await this.run();
      if (sent) this.log.log(`Payment reminders sent: ${sent}`);
    } catch (error) {
      this.log.warn(`Payment reminders failed: ${(error as Error).message}`);
    }
    this.timer = setTimeout(() => void this.loop(), 3 * HOUR_MS);
    this.timer.unref();
  }
}
