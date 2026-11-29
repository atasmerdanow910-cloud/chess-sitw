/**
 * Database migrations, applied in order and recorded in schema_migrations.
 * Never edit a migration that has been released: add a new one instead.
 */
export interface Migration {
  id: string;
  sql: string;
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
];
