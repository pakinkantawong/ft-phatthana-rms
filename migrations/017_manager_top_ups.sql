-- Money the manager puts into the drawer comes from their own account (the owner's rule,
-- 2026-10-10): the weekly top-up of the 10,000 baht change fund, and more whenever the drawer runs
-- out. The shop owes it back, and the manager takes it out of the money handed over on Saturday,
-- like the money they pay a customer for the shop (FR-30).
--
-- A top-up that is owed is marked on its drawer entry. What was recorded before this stays as it
-- was: real money put in, with nothing owed for it.
ALTER TABLE cash_movements ADD COLUMN owed_to_manager boolean NOT NULL DEFAULT false;
ALTER TABLE cash_movements ADD CONSTRAINT cash_movements_owed_check
  CHECK(NOT owed_to_manager OR (kind='TOP_UP' AND type='in'));
-- What the manager takes back settles either a refund they paid or a top-up they made.
ALTER TABLE manager_settlements ALTER COLUMN refund_id DROP NOT NULL;
ALTER TABLE manager_settlements ADD COLUMN top_up_id bigint REFERENCES cash_movements(id);
ALTER TABLE manager_settlements ADD CONSTRAINT manager_settlements_source_check
  CHECK(num_nonnulls(refund_id,top_up_id)=1);
CREATE INDEX manager_settlements_top_up_idx ON manager_settlements(top_up_id) WHERE top_up_id IS NOT NULL;
