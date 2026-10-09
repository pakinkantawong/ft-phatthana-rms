CREATE TABLE IF NOT EXISTS users (
 id uuid PRIMARY KEY, username text UNIQUE NOT NULL, name text NOT NULL,
 password_hash text NOT NULL, role text NOT NULL CHECK (role IN ('staff','manager')), active boolean NOT NULL DEFAULT true
);
CREATE TABLE IF NOT EXISTS sessions (id uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES users(id), expires_at timestamptz NOT NULL);
CREATE TABLE IF NOT EXISTS products (
 id text PRIMARY KEY, name text NOT NULL, color text NOT NULL, size text NOT NULL,
 barcode text UNIQUE, price integer NOT NULL CHECK(price>0), threshold integer NOT NULL DEFAULT 5 CHECK(threshold>=0)
);
CREATE TABLE IF NOT EXISTS stock (
 product_id text NOT NULL REFERENCES products(id), location text NOT NULL CHECK(location IN ('box','shelf')),
 quantity integer NOT NULL CHECK(quantity>=0), PRIMARY KEY(product_id,location)
);
CREATE TABLE IF NOT EXISTS sales (
 id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE, actor uuid NOT NULL REFERENCES users(id),
 created_at timestamptz NOT NULL DEFAULT now(), location text NOT NULL CHECK(location IN ('box','shelf')),
 method text NOT NULL CHECK(method IN ('เงินสด','พร้อมเพย์')), total integer NOT NULL CHECK(total>0),
 received integer NOT NULL CHECK(received>=total), change integer NOT NULL CHECK(change=received-total)
);
CREATE TABLE IF NOT EXISTS sale_items (
 sale_id uuid NOT NULL REFERENCES sales(id), product_id text NOT NULL REFERENCES products(id),
 name text NOT NULL, color text NOT NULL, size text NOT NULL, price integer NOT NULL CHECK(price>0),
 quantity integer NOT NULL CHECK(quantity>0), PRIMARY KEY(sale_id,product_id)
);
CREATE TABLE IF NOT EXISTS movements (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, product_id text NOT NULL REFERENCES products(id),
 type text NOT NULL, quantity integer NOT NULL CHECK(quantity>0), location text NOT NULL,
 actor uuid NOT NULL REFERENCES users(id), reference text NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS requests (
 key uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES users(id), fingerprint text NOT NULL,
 response jsonb NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS sales_date_idx ON sales(created_at);
CREATE INDEX IF NOT EXISTS movements_date_idx ON movements(created_at DESC);
