-- V2/V3: bill discounts, exchange rights, cancellations/refunds, cash drawer/day close,
-- stock counts, SKU holds, private evidence files and emergency-bill reconciliation.
-- Existing bills keep their amounts: subtotal=total, discount=0 and line net=price*quantity.
ALTER TABLE sales ADD COLUMN subtotal integer;
UPDATE sales SET subtotal=total;
ALTER TABLE sales ALTER COLUMN subtotal SET NOT NULL;
ALTER TABLE sales ADD COLUMN discount integer NOT NULL DEFAULT 0 CHECK(discount>=0);
ALTER TABLE sales ADD CONSTRAINT sales_discount_total CHECK(total=subtotal-discount);
ALTER TABLE sales ADD COLUMN status text NOT NULL DEFAULT 'active' CHECK(status IN ('active','cancelled'));
ALTER TABLE sales ADD COLUMN source text NOT NULL DEFAULT 'app' CHECK(source IN ('app','emergency'));
-- created_at is when the sale happened; recorded_at is when it entered the system.
ALTER TABLE sales ADD COLUMN recorded_at timestamptz NOT NULL DEFAULT now();
UPDATE sales SET recorded_at=created_at;
ALTER TABLE sale_items ADD COLUMN net integer;
UPDATE sale_items SET net=price*quantity;
ALTER TABLE sale_items ALTER COLUMN net SET NOT NULL;
ALTER TABLE sale_items ADD CONSTRAINT sale_items_net CHECK(net>=0 AND net<=price*quantity);

CREATE TABLE evidence_files (
  id uuid PRIMARY KEY, sha256 text NOT NULL, mime text NOT NULL CHECK(mime IN ('image/jpeg','image/png')),
  bytes bytea NOT NULL, size integer NOT NULL CHECK(size>0 AND size<=3145728),
  uploaded_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(sha256,uploaded_by)
);

-- A holding is what the customer still holds from a sale, paper bill or earlier exchange.
CREATE TABLE legacy_receipts (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  paper_no text NOT NULL CHECK(length(trim(paper_no))>0), sold_on date NOT NULL,
  note text NOT NULL DEFAULT '', evidence_id uuid REFERENCES evidence_files(id),
  actor uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(paper_no,sold_on)
);
CREATE TABLE holdings (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  sale_id uuid REFERENCES sales(id), legacy_id uuid REFERENCES legacy_receipts(id), exchange_id uuid,
  product_id text NOT NULL REFERENCES products(id), unit_price integer NOT NULL CHECK(unit_price>0),
  original_quantity integer NOT NULL CHECK(original_quantity>0),
  quantity integer NOT NULL CHECK(quantity>=0 AND quantity<=original_quantity),
  net integer NOT NULL CHECK(net>=0 AND (quantity>0 OR net=0)),
  CHECK(num_nonnulls(sale_id,legacy_id,exchange_id)=1)
);
INSERT INTO holdings(sale_id,product_id,unit_price,original_quantity,quantity,net)
  SELECT sale_id,product_id,price,quantity,quantity,net FROM sale_items;
CREATE TABLE exchanges (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  holding_id bigint NOT NULL REFERENCES holdings(id), quantity integer NOT NULL CHECK(quantity>0),
  from_product text NOT NULL REFERENCES products(id), to_product text NOT NULL REFERENCES products(id),
  return_location text NOT NULL CHECK(return_location IN ('box','shelf')),
  pick_location text NOT NULL CHECK(pick_location IN ('box','shelf')),
  value integer CHECK(value>=0), note text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','rejected')),
  requested_by uuid NOT NULL REFERENCES users(id), requested_at timestamptz NOT NULL DEFAULT now(),
  decided_by uuid REFERENCES users(id), decided_at timestamptz, decision_reason text,
  CHECK(from_product<>to_product)
);
ALTER TABLE holdings ADD CONSTRAINT holdings_exchange_fk FOREIGN KEY(exchange_id) REFERENCES exchanges(id);
CREATE INDEX holdings_sale_idx ON holdings(sale_id);
-- Defaults and exchange rights are filled by the database, so the previous API version keeps
-- writing valid bills while a deployment switches over.
CREATE FUNCTION sales_fill_subtotal() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN NEW.subtotal:=coalesce(NEW.subtotal,NEW.total); RETURN NEW; END $$;
CREATE TRIGGER sales_fill_subtotal BEFORE INSERT ON sales FOR EACH ROW EXECUTE FUNCTION sales_fill_subtotal();
CREATE FUNCTION sale_items_fill_net() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN NEW.net:=coalesce(NEW.net,NEW.price*NEW.quantity); RETURN NEW; END $$;
CREATE TRIGGER sale_items_fill_net BEFORE INSERT ON sale_items FOR EACH ROW EXECUTE FUNCTION sale_items_fill_net();
CREATE FUNCTION sale_items_holding() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO holdings(sale_id,product_id,unit_price,original_quantity,quantity,net)
    VALUES(NEW.sale_id,NEW.product_id,NEW.price,NEW.quantity,NEW.quantity,NEW.net);
  RETURN NULL;
END $$;
CREATE TRIGGER sale_items_holding AFTER INSERT ON sale_items FOR EACH ROW EXECUTE FUNCTION sale_items_holding();
CREATE INDEX holdings_legacy_idx ON holdings(legacy_id);
CREATE INDEX holdings_exchange_idx ON holdings(exchange_id);
CREATE INDEX exchanges_status_idx ON exchanges(status,requested_at);

CREATE TABLE sale_cancellations (
  id uuid PRIMARY KEY, sale_id uuid NOT NULL UNIQUE REFERENCES sales(id), reason text NOT NULL,
  actor uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE sale_cancellation_items (
  cancellation_id uuid NOT NULL REFERENCES sale_cancellations(id), product_id text NOT NULL REFERENCES products(id),
  location text NOT NULL CHECK(location IN ('box','shelf')), quantity integer NOT NULL CHECK(quantity>0),
  PRIMARY KEY(cancellation_id,product_id,location)
);
-- paid_from=manager means the manager advanced the refund from a personal account.
CREATE TABLE refunds (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  sale_id uuid REFERENCES sales(id), cancellation_id uuid UNIQUE REFERENCES sale_cancellations(id),
  amount integer NOT NULL CHECK(amount>0), method text NOT NULL CHECK(method IN ('เงินสด','พร้อมเพย์')),
  paid_from text NOT NULL CHECK(paid_from IN ('drawer','manager')), evidence_id uuid REFERENCES evidence_files(id),
  reason text NOT NULL, actor uuid NOT NULL REFERENCES users(id), business_date date NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK(method<>'พร้อมเพย์' OR evidence_id IS NOT NULL)
);
CREATE TABLE manager_settlements (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, refund_id uuid NOT NULL REFERENCES refunds(id),
  amount integer NOT NULL CHECK(amount>0), paid_from text NOT NULL CHECK(paid_from IN ('drawer','transfer')),
  note text NOT NULL DEFAULT '', actor uuid NOT NULL REFERENCES users(id), business_date date NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE cash_movements (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, business_date date NOT NULL,
  type text NOT NULL CHECK(type IN ('opening','in','out')), amount integer NOT NULL CHECK(amount>=0 AND (type='opening' OR amount>0)),
  reason text NOT NULL DEFAULT '', actor uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX cash_one_opening_idx ON cash_movements(business_date) WHERE type='opening';
-- Closing again creates a new revision; earlier revisions are never modified.
CREATE TABLE daily_closes (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, business_date date NOT NULL, revision integer NOT NULL CHECK(revision>0),
  counted_cash integer NOT NULL CHECK(counted_cash>=0), expected_cash integer NOT NULL, difference integer NOT NULL,
  summary jsonb NOT NULL, note text NOT NULL DEFAULT '', actor uuid NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(business_date,revision)
);
CREATE TABLE daily_close_items (
  close_id bigint NOT NULL REFERENCES daily_closes(id), category text NOT NULL, method text NOT NULL,
  count integer NOT NULL, amount bigint NOT NULL, PRIMARY KEY(close_id,category,method)
);

CREATE TABLE stock_counts (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  location text NOT NULL CHECK(location IN ('box','shelf')),
  status text NOT NULL DEFAULT 'counting' CHECK(status IN ('counting','submitted','approved','rejected','cancelled')),
  note text NOT NULL DEFAULT '', created_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now(),
  submitted_at timestamptz, decided_by uuid REFERENCES users(id), decided_at timestamptz, decision_reason text
);
CREATE TABLE stock_count_items (
  count_id uuid NOT NULL REFERENCES stock_counts(id), product_id text NOT NULL REFERENCES products(id),
  system_quantity integer NOT NULL CHECK(system_quantity>=0), counted integer CHECK(counted>=0 AND counted<=99999),
  PRIMARY KEY(count_id,product_id)
);
CREATE TABLE stock_adjustments (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, count_id uuid NOT NULL REFERENCES stock_counts(id),
  product_id text NOT NULL REFERENCES products(id), location text NOT NULL CHECK(location IN ('box','shelf')),
  before integer NOT NULL, after integer NOT NULL CHECK(after>=0), delta integer NOT NULL CHECK(delta<>0 AND after=before+delta),
  reason text NOT NULL, approved_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now()
);
-- Active holds stop sales, receipts, transfers and exchanges on that SKU/location.
CREATE TABLE sku_holds (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, product_id text NOT NULL REFERENCES products(id),
  location text NOT NULL CHECK(location IN ('box','shelf')), source text NOT NULL CHECK(source IN ('count','emergency')),
  source_id uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), released_at timestamptz
);
CREATE INDEX sku_holds_active_idx ON sku_holds(product_id,location) WHERE released_at IS NULL;
CREATE UNIQUE INDEX sku_holds_one_count_idx ON sku_holds(product_id,location) WHERE released_at IS NULL AND source='count';

CREATE TABLE emergency_batches (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  status text NOT NULL DEFAULT 'draft' CHECK(status IN ('draft','submitted','approved','rejected')),
  note text NOT NULL DEFAULT '', created_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now(),
  submitted_at timestamptz, decided_by uuid REFERENCES users(id), decided_at timestamptz, decision_reason text
);
-- received is the money the shop kept for the paper bill (after change).
CREATE TABLE emergency_bills (
  id uuid PRIMARY KEY, batch_id uuid NOT NULL REFERENCES emergency_batches(id),
  paper_no text NOT NULL CHECK(length(trim(paper_no))>0), sold_at timestamptz NOT NULL,
  location text NOT NULL CHECK(location IN ('box','shelf')), method text NOT NULL CHECK(method IN ('เงินสด','พร้อมเพย์')),
  discount integer NOT NULL DEFAULT 0 CHECK(discount>=0), received integer NOT NULL CHECK(received>=0),
  extra_collected integer NOT NULL DEFAULT 0 CHECK(extra_collected>=0), extra_refunded integer NOT NULL DEFAULT 0 CHECK(extra_refunded>=0),
  request_key uuid, evidence_id uuid REFERENCES evidence_files(id), sale_id uuid REFERENCES sales(id),
  resolution text CHECK(resolution IN ('linked','created')), note text NOT NULL DEFAULT '',
  created_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE emergency_bill_items (
  bill_id uuid NOT NULL REFERENCES emergency_bills(id) ON DELETE CASCADE, product_id text NOT NULL REFERENCES products(id),
  quantity integer NOT NULL CHECK(quantity>0), price integer NOT NULL CHECK(price>0), PRIMARY KEY(bill_id,product_id)
);
ALTER TABLE sales ADD COLUMN emergency_bill_id uuid UNIQUE REFERENCES emergency_bills(id);
CREATE INDEX emergency_bills_batch_idx ON emergency_bills(batch_id);
CREATE INDEX audit_logs_date_idx ON audit_logs(created_at DESC);
CREATE INDEX refunds_date_idx ON refunds(business_date);
CREATE INDEX cash_movements_date_idx ON cash_movements(business_date);
