-- A business day is started, traded in and closed. Closing is final: nothing more is sold or
-- recorded under that date, and the shop starts the next day explicitly. Before the first close
-- made with this version there are no rows here and days follow the calendar as they did.
CREATE TABLE business_days (
  business_date date PRIMARY KEY,
  opened_by uuid NOT NULL REFERENCES users(id), opened_at timestamptz NOT NULL DEFAULT now(),
  closed_by uuid REFERENCES users(id), closed_at timestamptz,
  CHECK((closed_at IS NULL)=(closed_by IS NULL))
);
-- Only one day can be open.
CREATE UNIQUE INDEX business_days_one_open_idx ON business_days((closed_at IS NULL)) WHERE closed_at IS NULL;
-- The day a bill, a received payment and a goods receipt are booked to. A day started in the
-- evening after a close carries the next date, so this can differ from the calendar day of the
-- timestamp. Empty on rows from before: those belong to their calendar day (Bangkok).
ALTER TABLE sales ADD COLUMN business_date date;
ALTER TABLE payment_records ADD COLUMN business_date date;
ALTER TABLE goods_receipts ADD COLUMN business_date date;
-- Money paid from the drawer for a goods receipt, and a receipt entered by mistake.
ALTER TABLE goods_receipts ADD COLUMN paid_cash integer NOT NULL DEFAULT 0 CHECK(paid_cash>=0);
ALTER TABLE goods_receipts ADD COLUMN cancelled_at timestamptz;
ALTER TABLE goods_receipts ADD COLUMN cancelled_by uuid REFERENCES users(id);
ALTER TABLE goods_receipts ADD COLUMN cancel_reason text;
-- Drawer entries: the document they belong to, whether they adjust the drawer to the cash
-- actually counted (manager only), and the entry they cancel.
ALTER TABLE cash_movements ADD COLUMN reference text NOT NULL DEFAULT '';
ALTER TABLE cash_movements ADD COLUMN adjustment boolean NOT NULL DEFAULT false;
ALTER TABLE cash_movements ADD COLUMN reverses bigint UNIQUE REFERENCES cash_movements(id);
