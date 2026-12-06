import { sql } from 'drizzle-orm';
import { bigint, boolean, integer, jsonb, pgEnum, pgTable, primaryKey, smallint, text, timestamp, uuid } from 'drizzle-orm/pg-core';

/**
 * Database tables as TypeScript, used for type-safe, parameterized queries.
 * The SQL that creates them lives in migrations/; a test checks both stay in sync.
 */

export const userRole = pgEnum('user_role', ['owner', 'seller', 'buyer']);
export const shopStatus = pgEnum('shop_status', ['pending', 'active', 'blocked']);
export const productStatus = pgEnum('product_status', ['active', 'hidden', 'deleted']);
export const orderStatus = pgEnum('order_status', ['new', 'confirmed', 'shipping', 'delivered', 'cancelled']);
export const messageKind = pgEnum('message_kind', ['text', 'photo', 'video', 'voice']);

const createdAt = () => timestamp('created_at', { withTimezone: true }).notNull().defaultNow();

export const users = pgTable('users', {
  id: uuid('id').primaryKey().defaultRandom(),
  role: userRole('role').notNull().default('buyer'),
  name: text('name').notNull(),
  /** E.164 without spaces: +99365123456. */
  phone: text('phone').unique(),
  email: text('email'),
  googleId: text('google_id').unique(),
  passwordHash: text('password_hash'),
  mustChangePassword: boolean('must_change_password').notNull().default(false),
  /** The owner's messages newer than this are new for the user. */
  broadcastsSeenAt: timestamp('broadcasts_seen_at', { withTimezone: true }),
  locale: text('locale').notNull().default('ru'),
  isBlocked: boolean('is_blocked').notNull().default(false),
  createdAt: createdAt(),
  updatedAt: timestamp('updated_at', { withTimezone: true }).notNull().defaultNow(),
});

export const shops = pgTable('shops', {
  id: uuid('id').primaryKey().defaultRandom(),
  ownerUserId: uuid('owner_user_id')
    .unique()
    .references(() => users.id, { onDelete: 'set null' }),
  name: text('name').notNull(),
  logo: text('logo'),
  description: text('description'),
  address: text('address'),
  phone: text('phone'),
  status: shopStatus('status').notNull().default('pending'),
  subscriptionUntil: timestamp('subscription_until', { withTimezone: true }),
  hours: text('hours'),
  legalName: text('legal_name'),
  returnPolicy: text('return_policy'),
  /** searchKey(name): lower case, no accents (see common/search.ts). */
  searchKey: text('search_key').notNull().default(''),
  createdAt: createdAt(),
  updatedAt: timestamp('updated_at', { withTimezone: true }).notNull().defaultNow(),
  planId: text('plan_id').notNull().default('trial'),
  /** One of the first traders: the owner may charge the "founder" price for the first months. */
  founder: boolean('founder').notNull().default(false),
  remindedAt: timestamp('reminded_at', { withTimezone: true }),
  /** Sum and number of the visible reviews' stars. */
  ratingSum: integer('rating_sum').notNull().default(0),
  ratingCount: integer('rating_count').notNull().default(0),
  /** "Verified trader", set by the owner. */
  verified: boolean('verified').notNull().default(false),
  /** Short code of the shop's link and QR code: /s/<code>. */
  publicCode: text('public_code')
    .notNull()
    .default(sql`lower(substr(md5(gen_random_uuid()::text), 1, 8))`),
});

export const invites = pgTable('invites', {
  id: uuid('id').primaryKey().defaultRandom(),
  /** SHA-256 of the code: a database leak does not reveal codes that still work. */
  codeHash: text('code_hash').notNull().unique(),
  shopId: uuid('shop_id')
    .notNull()
    .references(() => shops.id, { onDelete: 'cascade' }),
  sellerName: text('seller_name').notNull(),
  sellerPhone: text('seller_phone'),
  createdBy: uuid('created_by')
    .notNull()
    .references(() => users.id),
  expiresAt: timestamp('expires_at', { withTimezone: true }).notNull(),
  usedAt: timestamp('used_at', { withTimezone: true }),
  usedBy: uuid('used_by').references(() => users.id),
  revokedAt: timestamp('revoked_at', { withTimezone: true }),
  createdAt: createdAt(),
});

/** One row per signed-in device. The refresh token is stored only as a hash. */
export const sessions = pgTable('sessions', {
  id: uuid('id').primaryKey().defaultRandom(),
  userId: uuid('user_id')
    .notNull()
    .references(() => users.id, { onDelete: 'cascade' }),
  refreshHash: text('refresh_hash').notNull(),
  /** The previous refresh token, to recognise a stolen token being reused. */
  prevRefreshHash: text('prev_refresh_hash'),
  rotatedAt: timestamp('rotated_at', { withTimezone: true }),
  userAgent: text('user_agent'),
  /** The address this session was last refreshed from; a change adds a line to the IP log. */
  lastIp: text('last_ip'),
  createdAt: createdAt(),
  lastUsedAt: timestamp('last_used_at', { withTimezone: true }).notNull().defaultNow(),
  expiresAt: timestamp('expires_at', { withTimezone: true }).notNull(),
  revokedAt: timestamp('revoked_at', { withTimezone: true }),
});

/** Who did what in the owner and security area. Only ids, no personal data. */
export const auditLog = pgTable('audit_log', {
  id: bigint('id', { mode: 'number' }).primaryKey().generatedAlwaysAsIdentity(),
  actorUserId: uuid('actor_user_id').references(() => users.id, { onDelete: 'set null' }),
  action: text('action').notNull(),
  targetType: text('target_type'),
  targetId: text('target_id'),
  meta: jsonb('meta').notNull().default({}),
  createdAt: createdAt(),
});

/**
 * Where people registered, signed in and ordered from (day 10, the owner's decision): address, port
 * and time, for a police request about fraud. Only the owner reads it, every look is audited, kept 12
 * months. With mobile internet many phones share one address, so the port and the exact time matter.
 */
export const loginEvents = pgTable('login_events', {
  id: bigint('id', { mode: 'number' }).primaryKey().generatedAlwaysAsIdentity(),
  userId: uuid('user_id')
    .notNull()
    .references(() => users.id, { onDelete: 'cascade' }),
  kind: text('kind').notNull(),
  ip: text('ip').notNull(),
  port: integer('port'),
  device: text('device').notNull().default(''),
  note: text('note').notNull().default(''),
  createdAt: createdAt(),
});

export const categories = pgTable('categories', {
  id: text('id').primaryKey(),
  parentId: text('parent_id'),
  nameRu: text('name_ru').notNull(),
  nameTk: text('name_tk').notNull(),
  icon: text('icon').notNull().default('category'),
  sort: integer('sort').notNull().default(0),
  isActive: boolean('is_active').notNull().default(true),
});

export const products = pgTable('products', {
  id: uuid('id').primaryKey().defaultRandom(),
  shopId: uuid('shop_id')
    .notNull()
    .references(() => shops.id, { onDelete: 'cascade' }),
  categoryId: text('category_id')
    .notNull()
    .references(() => categories.id),
  title: text('title').notNull(),
  description: text('description').notNull().default(''),
  /** 1 TMT = 100 tenge. */
  priceTenge: bigint('price_tenge', { mode: 'number' }).notNull(),
  stock: integer('stock').notNull().default(0),
  status: productStatus('status').notNull().default('active'),
  views: integer('views').notNull().default(0),
  /** searchKey(title): lower case, no accents (see common/search.ts). */
  searchKey: text('search_key').notNull().default(''),
  createdAt: createdAt(),
  updatedAt: timestamp('updated_at', { withTimezone: true }).notNull().defaultNow(),
  /** Hidden by the owner after a complaint; the seller can't show it again. */
  moderationHiddenAt: timestamp('moderation_hidden_at', { withTimezone: true }),
  moderationReason: text('moderation_reason'),
  /** Stars of the visible reviews of orders with this product. */
  ratingSum: integer('rating_sum').notNull().default(0),
  ratingCount: integer('rating_count').notNull().default(0),
});

export const productVariants = pgTable('product_variants', {
  id: uuid('id').primaryKey().defaultRandom(),
  productId: uuid('product_id')
    .notNull()
    .references(() => products.id, { onDelete: 'cascade' }),
  name: text('name').notNull(),
  value: text('value').notNull(),
  priceDeltaTenge: bigint('price_delta_tenge', { mode: 'number' }).notNull().default(0),
  stock: integer('stock'),
  sort: integer('sort').notNull().default(0),
});

export const productMedia = pgTable('product_media', {
  id: uuid('id').primaryKey().defaultRandom(),
  productId: uuid('product_id')
    .notNull()
    .references(() => products.id, { onDelete: 'cascade' }),
  type: text('type').notNull().default('image'),
  path: text('path').notNull(),
  thumbPath: text('thumb_path').notNull(),
  width: integer('width').notNull(),
  height: integer('height').notNull(),
  bytes: integer('bytes').notNull(),
  sort: integer('sort').notNull().default(0),
  createdAt: createdAt(),
});

/** A buyer's saved products. Kept when a product is hidden; removed with the product or the user. */
export const favorites = pgTable(
  'favorites',
  {
    userId: uuid('user_id')
      .notNull()
      .references(() => users.id, { onDelete: 'cascade' }),
    productId: uuid('product_id')
      .notNull()
      .references(() => products.id, { onDelete: 'cascade' }),
    createdAt: createdAt(),
  },
  (t) => [primaryKey({ columns: [t.userId, t.productId] })],
);

/** One order = one shop. Prices, titles and contacts are copied in at the moment of ordering. */
export const orders = pgTable('orders', {
  id: uuid('id').primaryKey().defaultRandom(),
  /** Short number for people: "Order № 1049". */
  number: bigint('number', { mode: 'number' }).notNull().generatedAlwaysAsIdentity({ startWith: 1001 }).unique(),
  buyerId: uuid('buyer_id')
    .notNull()
    .references(() => users.id),
  shopId: uuid('shop_id')
    .notNull()
    .references(() => shops.id),
  status: orderStatus('status').notNull().default('new'),
  totalTenge: bigint('total_tenge', { mode: 'number' }).notNull(),
  customerName: text('customer_name').notNull(),
  customerPhone: text('customer_phone').notNull(),
  address: text('address').notNull(),
  comment: text('comment').notNull().default(''),
  cancelledBy: text('cancelled_by'),
  cancelReason: text('cancel_reason'),
  /** Idempotency key from the app: a repeated request returns the same order. */
  clientKey: uuid('client_key'),
  createdAt: createdAt(),
  updatedAt: timestamp('updated_at', { withTimezone: true }).notNull().defaultNow(),
});

export const orderItems = pgTable('order_items', {
  id: uuid('id').primaryKey().defaultRandom(),
  orderId: uuid('order_id')
    .notNull()
    .references(() => orders.id, { onDelete: 'cascade' }),
  productId: uuid('product_id')
    .notNull()
    .references(() => products.id),
  title: text('title').notNull(),
  priceTenge: bigint('price_tenge', { mode: 'number' }).notNull(),
  qty: integer('qty').notNull(),
  color: text('color'),
  size: text('size'),
  photoPath: text('photo_path'),
  sort: integer('sort').notNull().default(0),
});

export const orderEvents = pgTable('order_events', {
  id: bigint('id', { mode: 'number' }).primaryKey().generatedAlwaysAsIdentity(),
  orderId: uuid('order_id')
    .notNull()
    .references(() => orders.id, { onDelete: 'cascade' }),
  status: orderStatus('status').notNull(),
  actor: text('actor').notNull(),
  note: text('note'),
  createdAt: createdAt(),
});

/** One conversation per buyer and shop. Read/delivered marks are "everything up to message N". */
export const conversations = pgTable('conversations', {
  id: uuid('id').primaryKey().defaultRandom(),
  buyerId: uuid('buyer_id')
    .notNull()
    .references(() => users.id, { onDelete: 'cascade' }),
  shopId: uuid('shop_id')
    .notNull()
    .references(() => shops.id, { onDelete: 'cascade' }),
  lastSeq: bigint('last_seq', { mode: 'number' }).notNull().default(0),
  lastMessageAt: timestamp('last_message_at', { withTimezone: true }),
  buyerDeliveredSeq: bigint('buyer_delivered_seq', { mode: 'number' }).notNull().default(0),
  buyerReadSeq: bigint('buyer_read_seq', { mode: 'number' }).notNull().default(0),
  shopDeliveredSeq: bigint('shop_delivered_seq', { mode: 'number' }).notNull().default(0),
  shopReadSeq: bigint('shop_read_seq', { mode: 'number' }).notNull().default(0),
  blockedByBuyerAt: timestamp('blocked_by_buyer_at', { withTimezone: true }),
  blockedByShopAt: timestamp('blocked_by_shop_at', { withTimezone: true }),
  createdAt: createdAt(),
});

/** A photo, video or voice file of a chat. The row outlives the file (deletedAt) after the keeping period. */
export const chatMedia = pgTable('chat_media', {
  id: uuid('id').primaryKey().defaultRandom(),
  conversationId: uuid('conversation_id')
    .notNull()
    .references(() => conversations.id, { onDelete: 'cascade' }),
  uploaderId: uuid('uploader_id').references(() => users.id, { onDelete: 'set null' }),
  kind: messageKind('kind').notNull(),
  path: text('path').notNull(),
  thumbPath: text('thumb_path'),
  mime: text('mime').notNull(),
  bytes: integer('bytes').notNull(),
  width: integer('width'),
  height: integer('height'),
  durationMs: integer('duration_ms'),
  attached: boolean('attached').notNull().default(false),
  createdAt: createdAt(),
  deletedAt: timestamp('deleted_at', { withTimezone: true }),
});

export const messages = pgTable('messages', {
  id: uuid('id').primaryKey().defaultRandom(),
  conversationId: uuid('conversation_id')
    .notNull()
    .references(() => conversations.id, { onDelete: 'cascade' }),
  seq: bigint('seq', { mode: 'number' }).notNull(),
  senderId: uuid('sender_id').references(() => users.id, { onDelete: 'set null' }),
  side: text('side').$type<ChatSide>().notNull(),
  kind: messageKind('kind').notNull(),
  text: text('text').notNull().default(''),
  mediaId: uuid('media_id').references(() => chatMedia.id, { onDelete: 'set null' }),
  productId: uuid('product_id').references(() => products.id, { onDelete: 'set null' }),
  orderId: uuid('order_id').references(() => orders.id, { onDelete: 'set null' }),
  clientId: uuid('client_id'),
  createdAt: createdAt(),
});

/** Complaints; the owner works through them on day 7. */
export const reports = pgTable('reports', {
  id: uuid('id').primaryKey().defaultRandom(),
  reporterId: uuid('reporter_id').references(() => users.id, { onDelete: 'set null' }),
  targetType: text('target_type').notNull(),
  targetId: uuid('target_id').notNull(),
  reason: text('reason').notNull(),
  note: text('note').notNull().default(''),
  status: text('status').notNull().default('open'),
  createdAt: createdAt(),
  resolvedAt: timestamp('resolved_at', { withTimezone: true }),
  resolvedBy: uuid('resolved_by').references(() => users.id, { onDelete: 'set null' }),
  resolution: text('resolution'),
  ownerNote: text('owner_note').notNull().default(''),
});

/** A signed-in phone: its push token and the hash of its background-check key. One per session. */
export const devices = pgTable('devices', {
  id: uuid('id').primaryKey().defaultRandom(),
  userId: uuid('user_id')
    .notNull()
    .references(() => users.id, { onDelete: 'cascade' }),
  sessionId: uuid('session_id')
    .notNull()
    .unique()
    .references(() => sessions.id, { onDelete: 'cascade' }),
  platform: text('platform').notNull(),
  pushToken: text('push_token').unique(),
  pollHash: text('poll_hash').notNull(),
  createdAt: createdAt(),
  lastSeenAt: timestamp('last_seen_at', { withTimezone: true }).notNull().defaultNow(),
});

/** A buyer's review of a delivered order, and the shop's one answer. */
export const reviews = pgTable('reviews', {
  id: uuid('id').primaryKey().defaultRandom(),
  orderId: uuid('order_id')
    .notNull()
    .unique()
    .references(() => orders.id, { onDelete: 'cascade' }),
  shopId: uuid('shop_id')
    .notNull()
    .references(() => shops.id, { onDelete: 'cascade' }),
  buyerId: uuid('buyer_id').references(() => users.id, { onDelete: 'set null' }),
  rating: smallint('rating').notNull(),
  text: text('text').notNull().default(''),
  reply: text('reply'),
  repliedAt: timestamp('replied_at', { withTimezone: true }),
  hiddenAt: timestamp('hidden_at', { withTimezone: true }),
  hiddenReason: text('hidden_reason'),
  createdAt: createdAt(),
  updatedAt: timestamp('updated_at', { withTimezone: true }).notNull().defaultNow(),
});

/** The owner's message to all sellers or all buyers. */
export const broadcasts = pgTable('broadcasts', {
  id: uuid('id').primaryKey().defaultRandom(),
  audience: text('audience').$type<'sellers' | 'buyers'>().notNull(),
  title: text('title').notNull(),
  body: text('body').notNull(),
  createdBy: uuid('created_by').references(() => users.id, { onDelete: 'set null' }),
  createdAt: createdAt(),
  recipients: integer('recipients').notNull().default(0),
  pushed: integer('pushed').notNull().default(0),
});

/** Tariffs (spec, section 9); the owner edits prices and limits. */
export const plans = pgTable('plans', {
  id: text('id').primaryKey(),
  nameRu: text('name_ru').notNull(),
  nameTk: text('name_tk').notNull(),
  priceTenge: bigint('price_tenge', { mode: 'number' }).notNull(),
  /** Null: no limit. */
  productLimit: integer('product_limit'),
  priority: boolean('priority').notNull().default(false),
  sort: integer('sort').notNull().default(0),
  isActive: boolean('is_active').notNull().default(true),
});

/** One row of settings the owner edits: grace and reminder days, trial, founder price. */
export const platformSettings = pgTable('platform_settings', {
  id: boolean('id').primaryKey().default(true),
  graceDays: integer('grace_days').notNull().default(3),
  reminderDays: integer('reminder_days').notNull().default(5),
  trialDays: integer('trial_days').notNull().default(30),
  founderPriceTenge: bigint('founder_price_tenge', { mode: 'number' }).notNull().default(5000),
  founderMonths: integer('founder_months').notNull().default(3),
  founderSlots: integer('founder_slots').notNull().default(30),
  updatedAt: timestamp('updated_at', { withTimezone: true }).notNull().defaultNow(),
  updatedBy: uuid('updated_by').references(() => users.id, { onDelete: 'set null' }),
});

/** A subscription payment recorded by the owner; cancelling it restores the previous paid period. */
export const subscriptionPayments = pgTable('subscription_payments', {
  id: uuid('id').primaryKey().defaultRandom(),
  shopId: uuid('shop_id')
    .notNull()
    .references(() => shops.id, { onDelete: 'cascade' }),
  planId: text('plan_id')
    .notNull()
    .references(() => plans.id),
  months: integer('months').notNull(),
  amountTenge: bigint('amount_tenge', { mode: 'number' }).notNull(),
  method: text('method').$type<'cash' | 'transfer'>().notNull(),
  note: text('note').notNull().default(''),
  paidFrom: timestamp('paid_from', { withTimezone: true }).notNull(),
  paidUntil: timestamp('paid_until', { withTimezone: true }).notNull(),
  previousUntil: timestamp('previous_until', { withTimezone: true }),
  previousPlanId: text('previous_plan_id').references(() => plans.id),
  createdBy: uuid('created_by').references(() => users.id, { onDelete: 'set null' }),
  createdAt: createdAt(),
  cancelledAt: timestamp('cancelled_at', { withTimezone: true }),
  cancelledBy: uuid('cancelled_by').references(() => users.id, { onDelete: 'set null' }),
});

/** Home screen banners: a picture with a link to a shop or a category. */
export const banners = pgTable('banners', {
  id: uuid('id').primaryKey().defaultRandom(),
  imagePath: text('image_path').notNull(),
  thumbPath: text('thumb_path').notNull(),
  width: integer('width').notNull(),
  height: integer('height').notNull(),
  linkType: text('link_type').$type<'none' | 'shop' | 'category'>().notNull().default('none'),
  linkId: text('link_id'),
  title: text('title').notNull().default(''),
  sort: integer('sort').notNull().default(0),
  isActive: boolean('is_active').notNull().default(true),
  createdAt: createdAt(),
});

export const schema = {
  userRole,
  shopStatus,
  productStatus,
  users,
  shops,
  invites,
  sessions,
  auditLog,
  categories,
  products,
  productVariants,
  productMedia,
  favorites,
  orderStatus,
  orders,
  orderItems,
  orderEvents,
  messageKind,
  conversations,
  chatMedia,
  messages,
  reports,
  devices,
  plans,
  platformSettings,
  subscriptionPayments,
  banners,
  reviews,
  broadcasts,
};

export type UserRow = typeof users.$inferSelect;
export type ShopRow = typeof shops.$inferSelect;
export type InviteRow = typeof invites.$inferSelect;
export type SessionRow = typeof sessions.$inferSelect;
export type Role = UserRow['role'];
export type ProductRow = typeof products.$inferSelect;
export type ProductMediaRow = typeof productMedia.$inferSelect;
export type CategoryRow = typeof categories.$inferSelect;
export type OrderRow = typeof orders.$inferSelect;
export type OrderStatus = OrderRow['status'];
/** Which side of a conversation: the buyer or the shop (its seller). */
export type ChatSide = 'buyer' | 'shop';
export type ConversationRow = typeof conversations.$inferSelect;
export type MessageRow = typeof messages.$inferSelect;
export type ChatMediaRow = typeof chatMedia.$inferSelect;
export type MessageKind = MessageRow['kind'];
export type PlanRow = typeof plans.$inferSelect;
export type SettingsRow = typeof platformSettings.$inferSelect;
export type PaymentRow = typeof subscriptionPayments.$inferSelect;
export type BannerRow = typeof banners.$inferSelect;
export type ReviewRow = typeof reviews.$inferSelect;
export type BroadcastRow = typeof broadcasts.$inferSelect;
export type LoginEventRow = typeof loginEvents.$inferSelect;
