-- SE02 v.3 FR-07, FR-08, FR-09 and FR-32 (ERD 6): suppliers, the purchase price of goods
-- received, payments to suppliers as records of their own, and the cost of a sale when it was sold.
CREATE TABLE suppliers (
  id uuid PRIMARY KEY, code text NOT NULL UNIQUE CHECK(code ~ '^[A-Z0-9]{2,6}$'),
  name text NOT NULL CHECK(length(trim(name))>0),
  contact_name text NOT NULL DEFAULT '', phone text NOT NULL DEFAULT '', address text NOT NULL DEFAULT '',
  active boolean NOT NULL DEFAULT true, version integer NOT NULL DEFAULT 1,
  created_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now()
);
-- A receipt names its supplier and the supplier's own bill, and keeps what the goods cost.
ALTER TABLE goods_receipts ADD COLUMN supplier_id uuid REFERENCES suppliers(id);
ALTER TABLE goods_receipts ADD COLUMN supplier_invoice_no text NOT NULL DEFAULT '';
ALTER TABLE goods_receipts ADD COLUMN total_cost bigint NOT NULL DEFAULT 0 CHECK(total_cost>=0);
CREATE INDEX goods_receipts_supplier_idx ON goods_receipts(supplier_id);
-- Purchase price of one piece, in satang.
ALTER TABLE goods_receipt_items ADD COLUMN unit_cost integer CHECK(unit_cost>=0);
-- The latest purchase price of the item. Empty until it is received with a price: the shop's
-- opening stock comes from its files, which hold no purchase price.
ALTER TABLE products ADD COLUMN unit_cost integer CHECK(unit_cost>=0);
-- What the piece had cost when it was sold. Later receipts never change it.
ALTER TABLE sale_items ADD COLUMN unit_cost integer CHECK(unit_cost>=0);
-- Money really paid to a supplier for one receipt. A wrong one is cancelled, not erased.
CREATE TABLE supplier_payments (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  supplier_id uuid NOT NULL REFERENCES suppliers(id), receipt_id uuid NOT NULL REFERENCES goods_receipts(id),
  amount integer NOT NULL CHECK(amount>0), channel text NOT NULL CHECK(channel IN ('drawer','transfer','other')),
  reference_no text NOT NULL DEFAULT '', note text NOT NULL DEFAULT '', evidence_id uuid REFERENCES evidence_files(id),
  paid_at timestamptz NOT NULL DEFAULT now(), business_date date NOT NULL,
  recorded_by uuid NOT NULL REFERENCES users(id),
  cancelled_at timestamptz, cancelled_by uuid REFERENCES users(id), cancel_reason text,
  CHECK((cancelled_at IS NULL)=(cancelled_by IS NULL))
);
CREATE INDEX supplier_payments_supplier_idx ON supplier_payments(supplier_id);
CREATE INDEX supplier_payments_receipt_idx ON supplier_payments(receipt_id);
