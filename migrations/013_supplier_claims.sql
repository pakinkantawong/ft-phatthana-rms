-- SE02 v.3 FR-23, FR-24, FR-25 (ERD 8): goods of one receipt sent back to their supplier as a
-- claim. The manager approves the request, the goods leave stock when they are really sent, and
-- what the supplier gives back (taken off a bill, or money returned) is recorded as it happens.
CREATE TABLE supplier_claims (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  supplier_id uuid NOT NULL REFERENCES suppliers(id), receipt_id uuid NOT NULL REFERENCES goods_receipts(id),
  reason text NOT NULL CHECK(length(trim(reason))>0),
  status text NOT NULL DEFAULT 'REQUESTED' CHECK(status IN ('REQUESTED','APPROVED','REJECTED','SHIPPED','CLOSED')),
  total_cost bigint NOT NULL CHECK(total_cost>=0),
  requested_by uuid NOT NULL REFERENCES users(id), requested_at timestamptz NOT NULL DEFAULT now(),
  decided_by uuid REFERENCES users(id), decided_at timestamptz, decision_reason text,
  shipped_by uuid REFERENCES users(id), shipped_at timestamptz, closed_at timestamptz,
  CHECK((decided_at IS NULL)=(decided_by IS NULL)), CHECK((shipped_at IS NULL)=(shipped_by IS NULL))
);
CREATE INDEX supplier_claims_supplier_idx ON supplier_claims(supplier_id);
CREATE INDEX supplier_claims_receipt_idx ON supplier_claims(receipt_id);
-- One item of the claim: which goods of the receipt, where they are taken from to be sent back,
-- and the purchase price on that receipt.
CREATE TABLE supplier_claim_items (
  claim_id uuid NOT NULL REFERENCES supplier_claims(id), product_id text NOT NULL REFERENCES products(id),
  location text NOT NULL CHECK(location IN ('box','shelf')), quantity integer NOT NULL CHECK(quantity>0),
  unit_cost integer NOT NULL CHECK(unit_cost>=0), reason text NOT NULL DEFAULT '',
  PRIMARY KEY(claim_id,product_id,location)
);
-- What the supplier gave back for a claim. DEDUCT_BILL names the receipt whose bill the amount
-- was taken off; CASH_REFUND says how the money came. A wrong one is cancelled, not erased.
CREATE TABLE claim_settlements (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  claim_id uuid NOT NULL REFERENCES supplier_claims(id),
  type text NOT NULL CHECK(type IN ('DEDUCT_BILL','CASH_REFUND')), amount integer NOT NULL CHECK(amount>0),
  settled_on date NOT NULL, ref_doc_no text NOT NULL DEFAULT '', note text NOT NULL DEFAULT '',
  evidence_id uuid REFERENCES evidence_files(id),
  deduct_receipt_id uuid REFERENCES goods_receipts(id), channel text CHECK(channel IN ('drawer','transfer','other')),
  business_date date NOT NULL, recorded_by uuid NOT NULL REFERENCES users(id), recorded_at timestamptz NOT NULL DEFAULT now(),
  cancelled_at timestamptz, cancelled_by uuid REFERENCES users(id), cancel_reason text,
  CHECK((cancelled_at IS NULL)=(cancelled_by IS NULL)),
  CHECK((type='DEDUCT_BILL')=(deduct_receipt_id IS NOT NULL)), CHECK((type='CASH_REFUND')=(channel IS NOT NULL))
);
CREATE INDEX claim_settlements_claim_idx ON claim_settlements(claim_id);
CREATE INDEX claim_settlements_receipt_idx ON claim_settlements(deduct_receipt_id);
