-- A claim needs the purchase receipt of its goods (owner, 2026-10-23): every item names the receipt
-- it came in on and carries the price paid on it. There was no claim without one on the cloud.
ALTER TABLE supplier_claim_items ALTER COLUMN receipt_id SET NOT NULL;
ALTER TABLE supplier_claim_items ALTER COLUMN unit_cost SET NOT NULL;
