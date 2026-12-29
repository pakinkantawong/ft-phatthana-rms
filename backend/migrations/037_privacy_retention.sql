-- DR-04: personal data is kept only as long as the shop's policy says (TBD-03, decided
-- 8 Dec 2026), then erased or masked, with a record of each run. A picture past its time
-- keeps its row (other records point to it, and its hash still stops a slip being used twice)
-- but loses its content.
ALTER TABLE evidence_files ADD COLUMN erased_at timestamptz;
ALTER TABLE evidence_files DROP CONSTRAINT evidence_files_size_check;
ALTER TABLE evidence_files ADD CONSTRAINT evidence_files_size_check CHECK(
  (erased_at IS NULL AND size>0 AND size<=5242880) OR (erased_at IS NOT NULL AND size=0)
);

