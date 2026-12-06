import type { PoolClient } from 'pg';
import { searchKey } from '../common/search';

/**
 * Database migrations, applied in order and recorded in schema_migrations.
 * Never edit a migration that has been released: add a new one instead.
 */
export interface Migration {
  id: string;
  sql: string;
  /** Optional data fill done in code after the SQL, in the same transaction. */
  backfill?: (client: PoolClient) => Promise<void>;
}

/** Recomputes the search key of every row of a table from one text column, in batches. */
async function fillSearchKeys(client: PoolClient, table: 'products' | 'shops', column: 'title' | 'name'): Promise<void> {
  const rows = await client.query<{ id: string; text: string }>(`SELECT id, ${column} AS text FROM ${table}`);
  for (let i = 0; i < rows.rows.length; i += 500) {
    const batch = rows.rows.slice(i, i + 500);
    await client.query(
      `UPDATE ${table} AS t SET search_key = v.key FROM unnest($1::uuid[], $2::text[]) AS v(id, key) WHERE t.id = v.id`,
      [batch.map((r) => r.id), batch.map((r) => searchKey(r.text))],
    );
  }
}

export const migrations: Migration[] = [
  {
    id: '0001_users_shops_invites_sessions',
    sql: `
CREATE TYPE user_role AS ENUM ('owner', 'seller', 'buyer');
CREATE TYPE shop_status AS ENUM ('pending', 'active', 'blocked');

CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  role user_role NOT NULL DEFAULT 'buyer',
  name text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
  phone text UNIQUE CHECK (phone ~ '^\\+993[1-9][0-9]{7}$'),
  email text CHECK (char_length(email) <= 254),
  google_id text UNIQUE,
  password_hash text,
  must_change_password boolean NOT NULL DEFAULT false,
  locale text NOT NULL DEFAULT 'ru' CHECK (locale IN ('ru', 'tk')),
  is_blocked boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT users_can_sign_in CHECK (phone IS NOT NULL OR google_id IS NOT NULL)
);

CREATE TABLE shops (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id uuid UNIQUE REFERENCES users(id) ON DELETE SET NULL,
  name text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
  logo text,
  description text,
  address text,
  phone text,
  status shop_status NOT NULL DEFAULT 'pending',
  subscription_until timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE invites (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code_hash text NOT NULL UNIQUE,
  shop_id uuid NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
  seller_name text NOT NULL CHECK (char_length(seller_name) BETWEEN 1 AND 80),
  seller_phone text,
  created_by uuid NOT NULL REFERENCES users(id),
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  used_by uuid REFERENCES users(id),
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  refresh_hash text NOT NULL,
  prev_refresh_hash text,
  rotated_at timestamptz,
  user_agent text,
  created_at timestamptz NOT NULL DEFAULT now(),
  last_used_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz
);
CREATE INDEX sessions_active_by_user ON sessions (user_id) WHERE revoked_at IS NULL;

CREATE TABLE audit_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_user_id uuid REFERENCES users(id) ON DELETE SET NULL,
  action text NOT NULL,
  target_type text,
  target_id text,
  meta jsonb NOT NULL DEFAULT '{}',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX audit_log_by_time ON audit_log (created_at DESC);
`,
  },
  {
    id: '0002_categories_products_photos',
    sql: `
ALTER TABLE shops
  ADD COLUMN hours text CHECK (char_length(hours) <= 60),
  ADD COLUMN legal_name text CHECK (char_length(legal_name) <= 120),
  ADD COLUMN return_policy text CHECK (char_length(return_policy) <= 1000);

CREATE TABLE categories (
  id text PRIMARY KEY CHECK (id ~ '^[a-z][a-z0-9-]{1,39}$'),
  parent_id text REFERENCES categories(id),
  name_ru text NOT NULL CHECK (char_length(name_ru) BETWEEN 1 AND 60),
  name_tk text NOT NULL CHECK (char_length(name_tk) BETWEEN 1 AND 60),
  icon text NOT NULL DEFAULT 'category',
  sort integer NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true
);

INSERT INTO categories (id, name_ru, name_tk, icon, sort) VALUES
  ('clothes', 'Одежда', 'Eşikler', 'checkroom', 10),
  ('shoes', 'Обувь', 'Aýakgaplar', 'directions_walk', 20),
  ('phones', 'Телефоны', 'Telefonlar', 'smartphone', 30),
  ('electronics', 'Электроника', 'Elektronika', 'headphones', 40),
  ('home', 'Для дома', 'Öý üçin', 'chair', 50),
  ('kids', 'Детям', 'Çagalar üçin', 'toys', 60),
  ('beauty', 'Красота', 'Gözellik', 'spa', 70),
  ('accessories', 'Аксессуары', 'Aksessuarlar', 'watch', 80);

CREATE TYPE product_status AS ENUM ('active', 'hidden', 'deleted');

CREATE TABLE products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  shop_id uuid NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
  category_id text NOT NULL REFERENCES categories(id),
  title text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 120),
  description text NOT NULL DEFAULT '' CHECK (char_length(description) <= 2000),
  -- 1 TMT = 100 tenge; whole tenge avoid rounding errors with money
  price_tenge bigint NOT NULL CHECK (price_tenge > 0 AND price_tenge <= 1000000000),
  stock integer NOT NULL DEFAULT 0 CHECK (stock BETWEEN 0 AND 1000000),
  status product_status NOT NULL DEFAULT 'active',
  views integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX products_by_shop ON products (shop_id, created_at DESC) WHERE status <> 'deleted';
CREATE INDEX products_by_category ON products (category_id, created_at DESC) WHERE status = 'active';

CREATE TABLE product_variants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  name text NOT NULL CHECK (name IN ('color', 'size')),
  value text NOT NULL CHECK (char_length(value) BETWEEN 1 AND 40),
  price_delta_tenge bigint NOT NULL DEFAULT 0,
  stock integer CHECK (stock BETWEEN 0 AND 1000000),
  sort integer NOT NULL DEFAULT 0,
  UNIQUE (product_id, name, value)
);

CREATE TABLE product_media (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  type text NOT NULL DEFAULT 'image' CHECK (type IN ('image')),
  path text NOT NULL,
  thumb_path text NOT NULL,
  width integer NOT NULL,
  height integer NOT NULL,
  bytes integer NOT NULL,
  sort integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX product_media_by_product ON product_media (product_id, sort);
`,
  },
  {
    id: '0003_catalog_search_favorites',
    sql: `
-- Normalized text for search (see common/search.ts); filled by the server, not by SQL.
ALTER TABLE products ADD COLUMN search_key text NOT NULL DEFAULT '';
ALTER TABLE shops ADD COLUMN search_key text NOT NULL DEFAULT '';

CREATE TABLE favorites (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, product_id)
);
CREATE INDEX favorites_by_product ON favorites (product_id);

-- Catalog pages: in-stock products first, then newest or most viewed (the two main sortings).
CREATE INDEX products_catalog_new ON products ((stock = 0), created_at DESC, id DESC) WHERE status = 'active';
CREATE INDEX products_catalog_popular ON products ((stock = 0), views DESC, created_at DESC) WHERE status = 'active';
CREATE INDEX shops_visible ON shops (subscription_until) WHERE status = 'active';

-- Search "contains" ('%телефон%') uses a trigram index when the pg_trgm extension is installed.
-- Without it search still works, only slower on a very large catalog.
DO $$
BEGIN
  CREATE EXTENSION IF NOT EXISTS pg_trgm;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'pg_trgm is not available: search works without its index';
END
$$;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_trgm') THEN
    CREATE INDEX products_search_trgm ON products USING gin (search_key gin_trgm_ops) WHERE status = 'active';
    CREATE INDEX shops_search_trgm ON shops USING gin (search_key gin_trgm_ops);
  END IF;
END
$$;
`,
    backfill: async (client) => {
      await fillSearchKeys(client, 'products', 'title');
      await fillSearchKeys(client, 'shops', 'name');
    },
  },
  {
    id: '0004_orders',
    sql: `
CREATE TYPE order_status AS ENUM ('new', 'confirmed', 'shipping', 'delivered', 'cancelled');

-- One order = one shop (spec). Prices, titles and the buyer's contacts are copied in, so the order
-- keeps saying what was agreed even if the product or the profile changes later.
CREATE TABLE orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  number bigint GENERATED ALWAYS AS IDENTITY (START WITH 1001) UNIQUE,
  buyer_id uuid NOT NULL REFERENCES users(id),
  shop_id uuid NOT NULL REFERENCES shops(id),
  status order_status NOT NULL DEFAULT 'new',
  total_tenge bigint NOT NULL CHECK (total_tenge > 0),
  customer_name text NOT NULL CHECK (char_length(customer_name) BETWEEN 1 AND 80),
  customer_phone text NOT NULL CHECK (customer_phone ~ '^\\+993[1-9][0-9]{7}$'),
  address text NOT NULL CHECK (char_length(address) BETWEEN 1 AND 200),
  comment text NOT NULL DEFAULT '' CHECK (char_length(comment) <= 500),
  cancelled_by text CHECK (cancelled_by IN ('buyer', 'seller')),
  cancel_reason text CHECK (char_length(cancel_reason) <= 300),
  -- The app sends the same key when it repeats a request after a dropped connection: one order, not two.
  client_key uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX orders_client_key ON orders (buyer_id, client_key) WHERE client_key IS NOT NULL;
CREATE INDEX orders_by_buyer ON orders (buyer_id, created_at DESC);
CREATE INDEX orders_by_shop ON orders (shop_id, created_at DESC);
CREATE INDEX orders_new_by_shop ON orders (shop_id) WHERE status = 'new';

CREATE TABLE order_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES products(id),
  title text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 120),
  price_tenge bigint NOT NULL CHECK (price_tenge > 0),
  qty integer NOT NULL CHECK (qty BETWEEN 1 AND 99),
  color text CHECK (char_length(color) <= 40),
  size text CHECK (char_length(size) <= 40),
  photo_path text,
  sort integer NOT NULL DEFAULT 0
);
CREATE INDEX order_items_by_order ON order_items (order_id, sort);

-- Every status change: who and when. Shown as the order's history, and settles disputes.
CREATE TABLE order_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  order_id uuid NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  status order_status NOT NULL,
  actor text NOT NULL CHECK (actor IN ('buyer', 'seller', 'owner', 'system')),
  note text CHECK (char_length(note) <= 300),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX order_events_by_order ON order_events (order_id, id);
`,
  },
  {
    id: '0005_chat',
    sql: `
CREATE TYPE message_kind AS ENUM ('text', 'photo', 'video', 'voice');

-- One conversation per buyer and shop. Cards of a product or an order travel on the messages.
CREATE TABLE conversations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  buyer_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  shop_id uuid NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
  -- Messages are numbered 1, 2, 3 … in the order the server accepted them.
  last_seq bigint NOT NULL DEFAULT 0,
  last_message_at timestamptz,
  -- "Everything up to message N reached / was read by this side": one number, not a row per message.
  buyer_delivered_seq bigint NOT NULL DEFAULT 0,
  buyer_read_seq bigint NOT NULL DEFAULT 0,
  shop_delivered_seq bigint NOT NULL DEFAULT 0,
  shop_read_seq bigint NOT NULL DEFAULT 0,
  -- While either side has blocked the other, nobody writes in this conversation.
  blocked_by_buyer_at timestamptz,
  blocked_by_shop_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (buyer_id, shop_id)
);
CREATE INDEX conversations_by_buyer ON conversations (buyer_id, last_message_at DESC) WHERE last_seq > 0;
CREATE INDEX conversations_by_shop ON conversations (shop_id, last_message_at DESC) WHERE last_seq > 0;

-- Photos, videos and voice messages of chats. Files live outside the public media folder and are
-- given out only by temporary signed links. After the keeping period the file is deleted and the
-- row stays, so the conversation can say "file deleted".
CREATE TABLE chat_media (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id uuid NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  uploader_id uuid REFERENCES users(id) ON DELETE SET NULL,
  kind message_kind NOT NULL CHECK (kind <> 'text'),
  path text NOT NULL,
  thumb_path text,
  mime text NOT NULL,
  bytes integer NOT NULL CHECK (bytes > 0),
  width integer,
  height integer,
  duration_ms integer CHECK (duration_ms >= 0),
  attached boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  deleted_at timestamptz
);
CREATE INDEX chat_media_alive ON chat_media (created_at) WHERE deleted_at IS NULL;

CREATE TABLE messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id uuid NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  seq bigint NOT NULL,
  sender_id uuid REFERENCES users(id) ON DELETE SET NULL,
  side text NOT NULL CHECK (side IN ('buyer', 'shop')),
  kind message_kind NOT NULL,
  text text NOT NULL DEFAULT '' CHECK (char_length(text) <= 2000),
  media_id uuid REFERENCES chat_media(id) ON DELETE SET NULL,
  product_id uuid REFERENCES products(id) ON DELETE SET NULL,
  order_id uuid REFERENCES orders(id) ON DELETE SET NULL,
  -- The app's own id of the message: a repeat after a dropped connection is the same message.
  client_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (conversation_id, seq)
);
CREATE UNIQUE INDEX messages_client_id ON messages (sender_id, client_id) WHERE client_id IS NOT NULL;

-- Complaints about a conversation, a message, a shop, a product or a user. The owner handles them (day 7).
CREATE TABLE reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_id uuid REFERENCES users(id) ON DELETE SET NULL,
  target_type text NOT NULL CHECK (target_type IN ('conversation', 'message', 'shop', 'product', 'user')),
  target_id uuid NOT NULL,
  reason text NOT NULL CHECK (reason IN ('fraud', 'prohibited', 'wrong_info', 'spam', 'rude', 'other')),
  note text NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved', 'dismissed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  resolved_at timestamptz,
  resolved_by uuid REFERENCES users(id) ON DELETE SET NULL
);
CREATE INDEX reports_open ON reports (created_at) WHERE status = 'open';
-- One open complaint per person and target: pressing the button again does not pile up rows.
CREATE UNIQUE INDEX reports_once ON reports (reporter_id, target_type, target_id) WHERE status = 'open';

-- A phone signed in to an account (one row per session): where to send push notifications, and a
-- separate key that only lets the phone ask "is there anything new?" in the background.
CREATE TABLE devices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  session_id uuid NOT NULL UNIQUE REFERENCES sessions(id) ON DELETE CASCADE,
  platform text NOT NULL CHECK (platform IN ('android', 'ios', 'web')),
  push_token text UNIQUE CHECK (char_length(push_token) <= 4096),
  poll_hash text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX devices_by_user ON devices (user_id);
`,
  },
  {
    id: '0006_owner_panel',
    sql: `
-- Tariffs (spec, section 9). Prices live here, not in the code: the owner changes them in the app.
CREATE TABLE plans (
  id text PRIMARY KEY CHECK (id ~ '^[a-z][a-z0-9_]{1,30}$'),
  name_ru text NOT NULL CHECK (char_length(name_ru) BETWEEN 1 AND 40),
  name_tk text NOT NULL CHECK (char_length(name_tk) BETWEEN 1 AND 40),
  price_tenge bigint NOT NULL CHECK (price_tenge >= 0),
  -- Products a shop may keep; NULL: no limit.
  product_limit integer CHECK (product_limit > 0),
  -- "Pro": the shop's goods come first in the catalog.
  priority boolean NOT NULL DEFAULT false,
  sort integer NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true
);
INSERT INTO plans (id, name_ru, name_tk, price_tenge, product_limit, priority, sort) VALUES
  ('trial', 'Пробный', 'Synag', 0, 50, false, 0),
  ('start', 'Старт', 'Başlangyç', 10000, 50, false, 1),
  ('business', 'Бизнес', 'Biznes', 20000, 300, false, 2),
  ('pro', 'Про', 'Pro', 35000, NULL, true, 3);

-- The platform's settings, one row, edited by the owner (owner's decisions of day 7 as defaults).
CREATE TABLE platform_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  -- After the paid period the shop stays in the catalog this many days.
  grace_days integer NOT NULL DEFAULT 3 CHECK (grace_days BETWEEN 0 AND 30),
  -- The seller is reminded this many days before the end.
  reminder_days integer NOT NULL DEFAULT 5 CHECK (reminder_days BETWEEN 1 AND 30),
  trial_days integer NOT NULL DEFAULT 30 CHECK (trial_days BETWEEN 0 AND 365),
  -- "Founder" price for the first traders, for their first months.
  founder_price_tenge bigint NOT NULL DEFAULT 5000 CHECK (founder_price_tenge >= 0),
  founder_months integer NOT NULL DEFAULT 3 CHECK (founder_months BETWEEN 0 AND 24),
  founder_slots integer NOT NULL DEFAULT 30 CHECK (founder_slots BETWEEN 0 AND 1000),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid REFERENCES users(id) ON DELETE SET NULL
);
INSERT INTO platform_settings DEFAULT VALUES;

ALTER TABLE shops ADD COLUMN plan_id text NOT NULL DEFAULT 'trial' REFERENCES plans(id);
ALTER TABLE shops ADD COLUMN founder boolean NOT NULL DEFAULT false;
-- When the seller was last reminded about paying (one reminder a day at most).
ALTER TABLE shops ADD COLUMN reminded_at timestamptz;

-- Subscription payments, recorded by the owner (cash or transfer). A mistaken one can be cancelled:
-- the shop's paid period goes back to what it was before.
CREATE TABLE subscription_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  shop_id uuid NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
  plan_id text NOT NULL REFERENCES plans(id),
  months integer NOT NULL CHECK (months BETWEEN 1 AND 24),
  amount_tenge bigint NOT NULL CHECK (amount_tenge >= 0),
  method text NOT NULL CHECK (method IN ('cash', 'transfer')),
  note text NOT NULL DEFAULT '' CHECK (char_length(note) <= 300),
  paid_from timestamptz NOT NULL,
  paid_until timestamptz NOT NULL CHECK (paid_until > paid_from),
  previous_until timestamptz,
  previous_plan_id text REFERENCES plans(id),
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  cancelled_at timestamptz,
  cancelled_by uuid REFERENCES users(id) ON DELETE SET NULL
);
CREATE INDEX subscription_payments_by_shop ON subscription_payments (shop_id, created_at DESC);
CREATE INDEX subscription_payments_by_date ON subscription_payments (created_at) WHERE cancelled_at IS NULL;

-- The owner hides a product after a complaint; the seller cannot show it again.
ALTER TABLE products ADD COLUMN moderation_hidden_at timestamptz;
ALTER TABLE products ADD COLUMN moderation_reason text CHECK (char_length(moderation_reason) <= 300);

ALTER TABLE reports ADD COLUMN resolution text CHECK (resolution IN ('dismissed', 'product_hidden', 'shop_blocked', 'user_blocked'));
ALTER TABLE reports ADD COLUMN owner_note text NOT NULL DEFAULT '' CHECK (char_length(owner_note) <= 300);

-- Home screen banners (owner's decision 4a): a picture with a link to a shop or a category.
CREATE TABLE banners (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  image_path text NOT NULL,
  thumb_path text NOT NULL,
  width integer NOT NULL,
  height integer NOT NULL,
  link_type text NOT NULL DEFAULT 'none' CHECK (link_type IN ('none', 'shop', 'category')),
  link_id text CHECK (char_length(link_id) <= 64),
  title text NOT NULL DEFAULT '' CHECK (char_length(title) <= 80),
  sort integer NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((link_type = 'none') = (link_id IS NULL))
);
`,
  },
  {
    id: '0007_reviews_broadcasts_links',
    sql: `
-- Reviews (spec, section 4): after a delivered order the buyer gives 1 to 5 stars and a text; the
-- shop answers once (owner's decisions of day 8). Shown at once; the owner hides one after a complaint.
CREATE TABLE reviews (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL UNIQUE REFERENCES orders(id) ON DELETE CASCADE,
  shop_id uuid NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
  buyer_id uuid REFERENCES users(id) ON DELETE SET NULL,
  rating smallint NOT NULL CHECK (rating BETWEEN 1 AND 5),
  text text NOT NULL DEFAULT '' CHECK (char_length(text) <= 1000),
  reply text CHECK (char_length(reply) BETWEEN 1 AND 1000),
  replied_at timestamptz,
  hidden_at timestamptz,
  hidden_reason text CHECK (char_length(hidden_reason) <= 300),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX reviews_by_shop ON reviews (shop_id, created_at DESC);

-- Ratings kept with the shop and the product (recounted from the reviews on every change), so
-- catalog lists show them without counting reviews for every tile.
ALTER TABLE shops ADD COLUMN rating_sum integer NOT NULL DEFAULT 0;
ALTER TABLE shops ADD COLUMN rating_count integer NOT NULL DEFAULT 0;
ALTER TABLE products ADD COLUMN rating_sum integer NOT NULL DEFAULT 0;
ALTER TABLE products ADD COLUMN rating_count integer NOT NULL DEFAULT 0;

-- "Verified trader", set by the owner (decision 4a of day 8).
ALTER TABLE shops ADD COLUMN verified boolean NOT NULL DEFAULT false;

-- A short code for the shop's link and QR code (spec, section 11): https://<site>/s/<code>.
ALTER TABLE shops ADD COLUMN public_code text NOT NULL DEFAULT lower(substr(md5(gen_random_uuid()::text), 1, 8));
CREATE UNIQUE INDEX shops_public_code ON shops (public_code);

-- Complaints about reviews, and hiding a review as a decision.
ALTER TABLE reports DROP CONSTRAINT reports_target_type_check;
ALTER TABLE reports ADD CONSTRAINT reports_target_type_check
  CHECK (target_type IN ('conversation', 'message', 'shop', 'product', 'user', 'review'));
ALTER TABLE reports DROP CONSTRAINT reports_resolution_check;
ALTER TABLE reports ADD CONSTRAINT reports_resolution_check
  CHECK (resolution IN ('dismissed', 'product_hidden', 'shop_blocked', 'user_blocked', 'review_hidden'));

-- The owner's messages to all sellers or all buyers (decision 3a of day 8): push and in the app,
-- once a day at most for each group.
CREATE TABLE broadcasts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  audience text NOT NULL CHECK (audience IN ('sellers', 'buyers')),
  title text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 80),
  body text NOT NULL CHECK (char_length(body) BETWEEN 1 AND 1000),
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  -- Accounts it was meant for, and phones a push reached.
  recipients integer NOT NULL DEFAULT 0,
  pushed integer NOT NULL DEFAULT 0
);
CREATE INDEX broadcasts_by_audience ON broadcasts (audience, created_at DESC);
-- Messages newer than this are "new" for the user.
ALTER TABLE users ADD COLUMN broadcasts_seen_at timestamptz;
`,
  },
  {
    id: '0008_login_events',
    sql: `
-- Where people registered, signed in and ordered from (day 10, the owner's decision): address, port
-- and time, for a police request about fraud. Only the owner reads it, every look is audited, kept 12
-- months (a daily job deletes older rows).
CREATE TABLE login_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('register', 'login', 'google', 'refresh', 'order')),
  ip text NOT NULL,
  port integer,
  device text NOT NULL DEFAULT '',
  note text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX login_events_by_user ON login_events (user_id, created_at DESC);
CREATE INDEX login_events_old ON login_events (created_at);
-- The address a session was last refreshed from; a change adds one line to the log (not every refresh).
ALTER TABLE sessions ADD COLUMN last_ip text;
`,
  },
];
