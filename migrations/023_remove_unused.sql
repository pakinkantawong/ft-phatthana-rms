-- What nothing uses any more goes (owner, 2026-10-22), so the shop's data says only what the
-- system does. The live shop had none of it in use when this was written.
-- Paper receipts from before the system: no way in since 016. What a customer holds now comes
-- from a bill or an exchange only.
ALTER TABLE holdings DROP COLUMN legacy_id;
ALTER TABLE holdings ADD CONSTRAINT holdings_source_check CHECK(num_nonnulls(sale_id,exchange_id)=1);
DROP TABLE legacy_receipts;
-- Holding goods while counting: counts are made while the shop is open since 021.
DROP TABLE sku_holds;
-- The one-step exchange of before 016 (its columns were kept only for the switch-over).
ALTER TABLE exchanges
  DROP COLUMN holding_id, DROP COLUMN quantity, DROP COLUMN from_product, DROP COLUMN to_product,
  DROP COLUMN return_location, DROP COLUMN pick_location, DROP COLUMN value;
-- Discounts are out of scope (SE02 v.3): a bill's total is the sum of its lines, as the rule that
-- went with the column said.
ALTER TABLE sales DROP COLUMN discount;
ALTER TABLE sales ADD CONSTRAINT sales_total_is_lines CHECK(total=subtotal);
