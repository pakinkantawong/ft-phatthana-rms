-- Exchanges under the rules of SE02 v.3 (FR-15 to FR-20, ERD 4).
--
-- An exchange now runs in steps: the cashier checks the bill and the goods and asks; the manager
-- approves or refuses; the new goods are chosen and kept aside on the shelf; the difference
-- between what was first paid and today's price is paid or given back; then the old goods come
-- back to the shelf and the new ones leave it, together. Any goods for any goods, shelf only.
-- A bill written on paper before the system is no longer a way in (the owner's answer,
-- 2026-10-09): `legacy_receipts` and its rights stay as history and nothing reads them.
--
-- The columns of the older, one-step exchange (one piece for another of the same model) stay,
-- now optional, so the API version still running while this is deployed keeps working.
ALTER TABLE exchanges
  ALTER COLUMN holding_id DROP NOT NULL, ALTER COLUMN quantity DROP NOT NULL,
  ALTER COLUMN from_product DROP NOT NULL, ALTER COLUMN to_product DROP NOT NULL,
  ALTER COLUMN return_location DROP NOT NULL, ALTER COLUMN pick_location DROP NOT NULL,
  ADD COLUMN original_sale_id uuid REFERENCES sales(id),
  ADD COLUMN previous_exchange_id uuid REFERENCES exchanges(id),
  ADD COLUMN return_value_total integer NOT NULL DEFAULT 0 CHECK(return_value_total>=0),
  ADD COLUMN new_value_total integer CHECK(new_value_total>=0),
  -- New goods less the goods brought back: above zero the customer pays, below zero the shop gives back.
  ADD COLUMN difference integer,
  ADD COLUMN difference_method text CHECK(difference_method IN ('เงินสด','พร้อมเพย์')),
  ADD COLUMN received integer CHECK(received>=0),
  ADD COLUMN payment_record_id uuid REFERENCES payment_records(id),
  ADD COLUMN refund_id uuid REFERENCES refunds(id),
  ADD COLUMN completed_by uuid REFERENCES users(id), ADD COLUMN completed_at timestamptz,
  ADD COLUMN cancelled_by uuid REFERENCES users(id), ADD COLUMN cancelled_at timestamptz,
  ADD COLUMN cancel_reason text, ADD COLUMN business_date date;
CREATE INDEX exchanges_sale_idx ON exchanges(original_sale_id);

-- The check of the older three statuses is found by what it says, whatever it was named.
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT conname FROM pg_constraint WHERE conrelid='exchanges'::regclass AND contype='c'
      AND pg_get_constraintdef(oid) LIKE '%pending%' LOOP
    EXECUTE format('ALTER TABLE exchanges DROP CONSTRAINT %I', r.conname);
  END LOOP;
END $$;
ALTER TABLE exchanges ADD CONSTRAINT exchanges_status_check
  CHECK(status IN ('pending','approved','rejected','completed','cancelled'));

-- What the customer brings back. `holding_id` is the right it uses up: a line of the first bill
-- or of an earlier exchange (ERD: SourceSaleItem / SourceNewItem). Goods come back to the shelf.
CREATE TABLE exchange_return_items (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  exchange_id uuid NOT NULL REFERENCES exchanges(id),
  holding_id bigint NOT NULL REFERENCES holdings(id),
  product_id text NOT NULL REFERENCES products(id),
  quantity integer NOT NULL CHECK(quantity>0),
  -- What these pieces were first paid for, and what they had cost the shop.
  return_value integer NOT NULL CHECK(return_value>=0),
  unit_cost integer CHECK(unit_cost>=0),
  condition_result text NOT NULL CHECK(condition_result IN ('pass','defect')),
  condition_note text NOT NULL DEFAULT '',
  inspected_by uuid NOT NULL REFERENCES users(id),
  UNIQUE(exchange_id,holding_id)
);
-- What the customer takes instead, at today's price, from the shelf. A choice that was changed
-- stays, marked removed, with the reservation it had.
CREATE TABLE exchange_new_items (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  exchange_id uuid NOT NULL REFERENCES exchanges(id),
  product_id text NOT NULL REFERENCES products(id),
  quantity integer NOT NULL CHECK(quantity>0),
  unit_price integer NOT NULL CHECK(unit_price>0),
  unit_cost integer CHECK(unit_cost>=0),
  line_amount integer NOT NULL CHECK(line_amount>0),
  chosen_at timestamptz NOT NULL DEFAULT now(), removed_at timestamptz
);
CREATE UNIQUE INDEX exchange_new_items_one_idx ON exchange_new_items(exchange_id,product_id) WHERE removed_at IS NULL;
-- Goods kept aside on the shelf for an approved exchange (FR-17): HELD until the exchange is
-- finished (CONSUMED) or given up (RELEASED).
CREATE TABLE stock_reservations (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  new_item_id bigint NOT NULL REFERENCES exchange_new_items(id),
  product_id text NOT NULL REFERENCES products(id),
  location text NOT NULL DEFAULT 'shelf' CHECK(location='shelf'),
  quantity integer NOT NULL CHECK(quantity>0),
  status text NOT NULL DEFAULT 'HELD' CHECK(status IN ('HELD','RELEASED','CONSUMED')),
  reserved_at timestamptz NOT NULL DEFAULT now(), released_at timestamptz,
  CHECK((status='HELD')=(released_at IS NULL))
);
CREATE UNIQUE INDEX stock_reservations_one_held_idx ON stock_reservations(new_item_id) WHERE status='HELD';
CREATE INDEX stock_reservations_held_idx ON stock_reservations(product_id,location) WHERE status='HELD';

-- Whatever takes goods off a shelf (a sale, a move, a claim, a count) cannot take what is kept
-- aside, and nothing can be kept aside that is not there.
CREATE FUNCTION stock_keep_reserved() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE held bigint;
BEGIN
  IF NEW.quantity<OLD.quantity THEN
    SELECT coalesce(sum(quantity),0) INTO held FROM stock_reservations
      WHERE product_id=NEW.product_id AND location=NEW.location AND status='HELD';
    IF NEW.quantity<held THEN
      RAISE EXCEPTION 'stock is kept aside for an exchange' USING ERRCODE='23514', CONSTRAINT='stock_reserved';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER stock_keep_reserved BEFORE UPDATE OF quantity ON stock FOR EACH ROW EXECUTE FUNCTION stock_keep_reserved();
CREATE FUNCTION reservation_fits_stock() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE have integer; held bigint;
BEGIN
  SELECT quantity INTO have FROM stock WHERE product_id=NEW.product_id AND location=NEW.location FOR UPDATE;
  SELECT coalesce(sum(quantity),0) INTO held FROM stock_reservations
    WHERE product_id=NEW.product_id AND location=NEW.location AND status='HELD';
  IF have IS NULL OR have-held<NEW.quantity THEN
    RAISE EXCEPTION 'not enough free stock to keep aside' USING ERRCODE='23514', CONSTRAINT='stock_reserved';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER reservation_fits_stock BEFORE INSERT ON stock_reservations FOR EACH ROW EXECUTE FUNCTION reservation_fits_stock();

-- ---- Exchanges made under the older rule read like the new ones.
INSERT INTO exchange_return_items(exchange_id,holding_id,product_id,quantity,return_value,condition_result,inspected_by)
  SELECT e.id,e.holding_id,e.from_product,e.quantity,
    CASE WHEN e.status='approved' THEN coalesce(e.value,0)
         WHEN h.quantity<=e.quantity THEN h.net
         ELSE (h.net::bigint*e.quantity/h.quantity)::integer END,
    'pass',e.requested_by
  FROM exchanges e JOIN holdings h ON h.id=e.holding_id;
INSERT INTO exchange_new_items(exchange_id,product_id,quantity,unit_price,line_amount,chosen_at)
  SELECT e.id,e.to_product,e.quantity,h.unit_price,e.value,coalesce(e.decided_at,e.requested_at)
  FROM exchanges e JOIN holdings h ON h.id=e.holding_id WHERE e.status='approved' AND e.value>0;
-- The bill a chain of exchanges started from.
WITH RECURSIVE chain AS (
  SELECT e.id,h.sale_id,h.exchange_id AS via FROM exchanges e JOIN holdings h ON h.id=e.holding_id
  UNION ALL
  SELECT c.id,h.sale_id,h.exchange_id FROM chain c JOIN exchanges p ON p.id=c.via JOIN holdings h ON h.id=p.holding_id
    WHERE c.sale_id IS NULL AND c.via IS NOT NULL
)
UPDATE exchanges e SET original_sale_id=c.sale_id FROM chain c WHERE c.id=e.id AND c.sale_id IS NOT NULL;
UPDATE exchanges e SET previous_exchange_id=h.exchange_id FROM holdings h WHERE h.id=e.holding_id AND h.exchange_id IS NOT NULL;
UPDATE exchanges e SET return_value_total=(SELECT coalesce(sum(r.return_value),0) FROM exchange_return_items r WHERE r.exchange_id=e.id);
-- An approved exchange of the older rule had swapped the goods at once, at the same value: it is finished.
UPDATE exchanges SET status='completed',completed_by=decided_by,completed_at=decided_at,new_value_total=return_value_total,difference=0,
  business_date=((decided_at AT TIME ZONE 'Asia/Bangkok')+interval '7 hours')::date WHERE status='approved';
-- A request still waiting on a paper bill cannot go on under the new rule.
UPDATE exchanges SET status='cancelled',cancelled_at=now(),cancel_reason='บิลกระดาษก่อนมีระบบ: เปลี่ยนในระบบไม่ได้แล้ว'
  WHERE status='pending' AND original_sale_id IS NULL;
ALTER TABLE exchanges
  ADD CONSTRAINT exchanges_completed_check CHECK((status='completed')=(completed_at IS NOT NULL)),
  ADD CONSTRAINT exchanges_cancelled_check CHECK((status='cancelled')=(cancelled_at IS NOT NULL));

-- ---- The money of a difference.
-- Given back: a refund that names its exchange (from the drawer, or paid by the manager).
ALTER TABLE refunds ADD COLUMN exchange_id uuid REFERENCES exchanges(id);
-- Paid by the customer: money received (cash, or confirmed by the gateway) and used for the exchange.
ALTER TABLE payment_allocations ADD COLUMN exchange_id uuid REFERENCES exchanges(id);
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT conname FROM pg_constraint WHERE conrelid='payment_allocations'::regclass AND contype='c'
      AND pg_get_constraintdef(oid) LIKE '%unallocated%' LOOP
    EXECUTE format('ALTER TABLE payment_allocations DROP CONSTRAINT %I', r.conname);
  END LOOP;
END $$;
ALTER TABLE payment_allocations
  ADD CONSTRAINT payment_allocations_account_check CHECK(account IN ('unallocated','sale','refund','exchange')),
  ADD CONSTRAINT payment_allocations_check CHECK(
    (account='unallocated' AND sale_id IS NULL AND refund_id IS NULL AND exchange_id IS NULL) OR
    (account='sale' AND sale_id IS NOT NULL AND refund_id IS NULL AND exchange_id IS NULL) OR
    (account='refund' AND sale_id IS NULL AND refund_id IS NOT NULL AND exchange_id IS NULL) OR
    (account='exchange' AND sale_id IS NULL AND refund_id IS NULL AND exchange_id IS NOT NULL));
CREATE UNIQUE INDEX payment_exchange_credit_idx ON payment_allocations(exchange_id) WHERE account='exchange' AND amount>0;
-- A QR asked for the difference of an exchange names it, so the exchange is finished the moment
-- the gateway confirms the money.
ALTER TABLE gateway_payments ADD COLUMN exchange_id uuid REFERENCES exchanges(id);
CREATE INDEX gateway_payments_exchange_idx ON gateway_payments(exchange_id) WHERE exchange_id IS NOT NULL;
