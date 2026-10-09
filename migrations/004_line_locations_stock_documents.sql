-- SE02 ERD-2: the pick location belongs to each bill line, so one bill can take goods
-- from both the box and the shelf. sales.location stays as the bill default.
-- Existing lines take their bill's location; no amount, stock or bill number changes.
ALTER TABLE sale_items ADD COLUMN location text CHECK(location IN ('box','shelf'));
UPDATE sale_items i SET location=s.location FROM sales s WHERE s.id=i.sale_id;
ALTER TABLE sale_items ALTER COLUMN location SET NOT NULL;
-- Filled by the database when absent, so the previous API version keeps writing valid
-- bills while a deployment switches over.
CREATE FUNCTION sale_items_fill_location() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.location:=coalesce(NEW.location,(SELECT location FROM sales WHERE id=NEW.sale_id));
  RETURN NEW;
END $$;
CREATE TRIGGER sale_items_fill_location BEFORE INSERT ON sale_items FOR EACH ROW EXECUTE FUNCTION sale_items_fill_location();

-- SE02 ERD-6: receiving and moving stock are numbered documents with their own lines.
-- Earlier receipts and transfers remain as movements only; no document is invented for them.
CREATE TABLE goods_receipts (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  received_by uuid NOT NULL REFERENCES users(id), supplier_ref text NOT NULL DEFAULT '',
  request_key uuid NOT NULL UNIQUE, received_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE goods_receipt_items (
  receipt_id uuid NOT NULL REFERENCES goods_receipts(id), product_id text NOT NULL REFERENCES products(id),
  location text NOT NULL CHECK(location IN ('box','shelf')), quantity integer NOT NULL CHECK(quantity>0),
  PRIMARY KEY(receipt_id,product_id,location)
);
CREATE TABLE stock_transfers (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  created_by uuid NOT NULL REFERENCES users(id), request_key uuid NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE stock_transfer_items (
  transfer_id uuid NOT NULL REFERENCES stock_transfers(id), product_id text NOT NULL REFERENCES products(id),
  from_location text NOT NULL CHECK(from_location IN ('box','shelf')),
  to_location text NOT NULL CHECK(to_location IN ('box','shelf')),
  quantity integer NOT NULL CHECK(quantity>0),
  CHECK(from_location<>to_location), PRIMARY KEY(transfer_id,product_id)
);
CREATE INDEX goods_receipts_date_idx ON goods_receipts(received_at DESC);
CREATE INDEX stock_transfers_date_idx ON stock_transfers(created_at DESC);
