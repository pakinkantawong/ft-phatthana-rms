-- Emergency (paper) bills were taken out of the shop's process and are not in SE02 v.3 (owner, 2026-10-22).
-- The live shop had no emergency batch, bill, sale or hold when this was written, so nothing is lost.
-- A sale now always comes from the app, and only a stock count can hold a SKU.
ALTER TABLE sales DROP COLUMN emergency_bill_id;
ALTER TABLE sales DROP COLUMN source;
DROP TABLE emergency_bill_items;
DROP TABLE emergency_bills;
DROP TABLE emergency_batches;
ALTER TABLE sku_holds DROP CONSTRAINT sku_holds_source_check;
ALTER TABLE sku_holds ADD CONSTRAINT sku_holds_source_check CHECK(source='count');
