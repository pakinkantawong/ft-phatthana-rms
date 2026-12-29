-- products remains the SKU table, so every existing FK and receipt keeps its identity.
CREATE TABLE product_models (
  id text PRIMARY KEY, name text NOT NULL CHECK(length(trim(name))>0)
);
ALTER TABLE products ADD COLUMN model_id text REFERENCES product_models(id);
ALTER TABLE products ADD COLUMN unit text NOT NULL DEFAULT 'ชิ้น';
ALTER TABLE products ADD COLUMN version integer NOT NULL DEFAULT 1;
-- Do not guess that two old items are the same model merely because names match.
INSERT INTO product_models(id,name) SELECT id,name FROM products;
UPDATE products SET model_id=id;
ALTER TABLE products ALTER COLUMN model_id SET NOT NULL;
ALTER TABLE products DROP CONSTRAINT IF EXISTS products_barcode_key;
CREATE TABLE barcode_refs (
  product_id text NOT NULL REFERENCES products(id), code text NOT NULL CHECK(length(trim(code))>0),
  PRIMARY KEY(product_id,code)
);
CREATE INDEX barcode_refs_code_idx ON barcode_refs(code);
INSERT INTO barcode_refs(product_id,code) SELECT id,barcode FROM products WHERE barcode IS NOT NULL AND trim(barcode)<>'';
CREATE TABLE price_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  product_id text NOT NULL REFERENCES products(id), old_price integer, price integer NOT NULL CHECK(price>0),
  actor uuid REFERENCES users(id), reason text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO price_history(product_id,price,reason) SELECT id,price,'migration baseline' FROM products;
CREATE TABLE audit_logs (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, actor uuid NOT NULL REFERENCES users(id),
  action text NOT NULL, reference text NOT NULL, details jsonb NOT NULL DEFAULT '{}',
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE users ADD COLUMN version integer NOT NULL DEFAULT 1;
ALTER TABLE sales ADD COLUMN actor_name text;
UPDATE sales SET actor_name=users.name FROM users WHERE users.id=sales.actor;
ALTER TABLE sales ALTER COLUMN actor_name SET NOT NULL;
CREATE INDEX price_history_product_idx ON price_history(product_id,id DESC);
CREATE INDEX sales_actor_idx ON sales(actor,number DESC);
