import { DynamicModule, Global, Inject, Module, OnApplicationShutdown, Provider } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import Redis from 'ioredis';
import { AdminCatalogController, AdminCatalogService } from './admin/admin-catalog';
import { AdminPlatformController } from './admin/admin-platform.controller';
import { AdminShopsController, AdminShopsService } from './admin/admin-shops';
import { AdminUsersController, AdminUsersService } from './admin/admin-users.controller';
import { ModerationController, ModerationService } from './admin/moderation';
import { PlatformService } from './admin/platform.service';
import { RemindersService } from './admin/reminders.service';
import { StatsController, StatsService } from './admin/stats';
import { AuditModule } from './audit/audit.service';
import { AdminBroadcastsController, AnnouncementsController, BroadcastsService } from './broadcasts/broadcasts';
import { AuthController } from './auth/auth.controller';
import { AuthService } from './auth/auth.service';
import { GOOGLE_VERIFIER, GoogleVerifier, JoseGoogleVerifier } from './auth/google-verifier';
import { AuthGuard, RolesGuard } from './auth/guards';
import { CatalogController } from './catalog/catalog.controller';
import { ChatMediaController, ChatsController, ReportsController, SellerChatsController } from './chat/chat.controller';
import { ChatMediaService } from './chat/chat-media.service';
import { ChatService } from './chat/chat.service';
import { CatalogService } from './catalog/catalog.service';
import { PasswordService } from './auth/password.service';
import { TokensService } from './auth/tokens.service';
import { MemoryRateLimitStore, RATE_LIMIT_STORE, RateLimitGuard, RateLimitStore, RedisRateLimitStore } from './common/rate-limit';
import { CONFIG, ConfigModule } from './config/config.module';
import { AppConfig } from './config/env';
import { DbModule } from './db/db.module';
import { FavoritesController } from './favorites/favorites.controller';
import { FavoritesService } from './favorites/favorites.service';
import { HealthController } from './health/health.controller';
import { ShopLinkController } from './links/shop-link';
import { AdminInvitesController, InvitesController } from './invites/invites.controller';
import { InvitesService } from './invites/invites.service';
import { OrdersController, SellerOrdersController } from './orders/orders.controller';
import { OrdersService } from './orders/orders.service';
import { SellerController } from './seller/seller.controller';
import { SellerStatsService } from './seller/seller-stats';
import { MediaService } from './media/media.service';
import { CategoriesController } from './products/categories.controller';
import { AppConfigController, DevicesController, DevicesService } from './push/devices';
import { createPushSender, PUSH_SENDER, PushSender, PushService } from './push/push.service';
import { RealtimeService } from './realtime/realtime.service';
import { IpLogService } from './security/ip-log';
import { ProductsService } from './products/products.service';
import { CatalogReviewsController, OrderReviewController, ReviewsService, SellerReviewsController } from './reviews/reviews';
import { MeController } from './users/me.controller';
import { UsersService } from './users/users.service';

export interface AppModuleOptions {
  /** Tests replace Google's key server with local keys. */
  googleVerifier?: GoogleVerifier;
  rateLimitStore?: RateLimitStore;
  /** Tests catch push notifications instead of sending them to Google. */
  pushSender?: PushSender;
}

@Global()
@Module({})
class RateLimitModule implements OnApplicationShutdown {
  constructor(@Inject(RATE_LIMIT_STORE) private readonly store: RateLimitStore) {}

  async onApplicationShutdown(): Promise<void> {
    await this.store.close?.();
  }
}

/** Root module. Feature modules (shops, products, orders, chat) are added day by day. */
@Module({})
export class AppModule {
  static forRoot(config: AppConfig, options: AppModuleOptions = {}): DynamicModule {
    const rateLimitStore: Provider = {
      provide: RATE_LIMIT_STORE,
      useFactory: (): RateLimitStore =>
        options.rateLimitStore ??
        (config.redisUrl ? new RedisRateLimitStore(new Redis(config.redisUrl, { maxRetriesPerRequest: 2 })) : new MemoryRateLimitStore()),
    };
    const pushSender: Provider = {
      provide: PUSH_SENDER,
      useFactory: (): PushSender => options.pushSender ?? createPushSender(config),
    };
    const googleVerifier: Provider = {
      provide: GOOGLE_VERIFIER,
      inject: [CONFIG],
      useFactory: (cfg: AppConfig): GoogleVerifier => options.googleVerifier ?? new JoseGoogleVerifier(cfg.auth.googleClientIds),
    };

    return {
      module: AppModule,
      imports: [
        ConfigModule.forRoot(config),
        DbModule,
        AuditModule,
        { module: RateLimitModule, providers: [rateLimitStore], exports: [RATE_LIMIT_STORE] },
      ],
      controllers: [
        HealthController,
        AuthController,
        MeController,
        InvitesController,
        AdminInvitesController,
        AdminUsersController,
        AdminShopsController,
        AdminPlatformController,
        AdminCatalogController,
        ModerationController,
        StatsController,
        OrderReviewController,
        CatalogReviewsController,
        SellerReviewsController,
        AnnouncementsController,
        AdminBroadcastsController,
        ShopLinkController,
        SellerController,
        CategoriesController,
        CatalogController,
        FavoritesController,
        OrdersController,
        SellerOrdersController,
        ChatsController,
        SellerChatsController,
        ChatMediaController,
        ReportsController,
        DevicesController,
        AppConfigController,
      ],
      providers: [
        googleVerifier,
        PasswordService,
        TokensService,
        AuthService,
        UsersService,
        InvitesService,
        MediaService,
        ProductsService,
        CatalogService,
        FavoritesService,
        OrdersService,
        pushSender,
        RealtimeService,
        PushService,
        ChatMediaService,
        ChatService,
        DevicesService,
        PlatformService,
        AdminUsersService,
        AdminShopsService,
        AdminCatalogService,
        ModerationService,
        StatsService,
        RemindersService,
        ReviewsService,
        SellerStatsService,
        BroadcastsService,
        IpLogService,
        // Order matters: who is it → may this role do it → not too often.
        { provide: APP_GUARD, useClass: AuthGuard },
        { provide: APP_GUARD, useClass: RolesGuard },
        { provide: APP_GUARD, useClass: RateLimitGuard },
      ],
    };
  }
}
