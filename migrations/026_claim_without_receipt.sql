-- Claims (owner, 2026-10-23): goods with no receipt in the system (the opening stock was counted
-- in, not received) may be claimed too, naming the supplier and the purchase price of a piece;
-- and the request may carry a photo of the damage.
ALTER TABLE supplier_claims ALTER COLUMN receipt_id DROP NOT NULL;
ALTER TABLE supplier_claims ADD COLUMN evidence_id uuid REFERENCES evidence_files(id);
