-- Counting while the shop is open (owner, 2026-10-22): nothing is held any more. Each number keeps
-- the moment it was counted, and the system's quantity at that moment is what it is compared with,
-- so goods sold after they were counted are not counted as missing.
ALTER TABLE stock_count_items ADD COLUMN counted_at timestamptz;
-- The whole shop at once, split by company: one round, many parts. A part is taken by the person
-- who counts it, so two people do not count the same shelf.
ALTER TABLE stock_counts ADD COLUMN round_id uuid;
ALTER TABLE stock_counts ADD COLUMN part_label text;
ALTER TABLE stock_counts ADD COLUMN claimed_by uuid REFERENCES users(id);
ALTER TABLE stock_counts ADD COLUMN claimed_at timestamptz;
CREATE INDEX stock_counts_round_idx ON stock_counts(round_id) WHERE round_id IS NOT NULL;
-- Counts that were open when holding stopped let their goods go.
UPDATE sku_holds SET released_at=now() WHERE released_at IS NULL AND source='count';
