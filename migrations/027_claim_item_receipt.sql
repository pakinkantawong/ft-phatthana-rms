-- Claims start from the damaged goods (owner, 2026-10-23): each item names the receipt it came in
-- on (SE02 v.3 FR-23, the original purchase bill), or none for goods counted in before the system,
-- whose purchase price the manager gives when approving.
ALTER TABLE supplier_claim_items ADD COLUMN receipt_id uuid REFERENCES goods_receipts(id);
UPDATE supplier_claim_items i SET receipt_id=k.receipt_id FROM supplier_claims k WHERE k.id=i.claim_id;
CREATE INDEX supplier_claim_items_receipt_idx ON supplier_claim_items(receipt_id);
ALTER TABLE supplier_claim_items ALTER COLUMN unit_cost DROP NOT NULL;
ALTER TABLE supplier_claims DROP COLUMN receipt_id;
