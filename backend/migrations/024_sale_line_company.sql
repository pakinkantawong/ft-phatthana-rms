-- A bill line keeps the company of its product as it was when sold, beside its name, colour and
-- size (owner, 2026-10-23): the customer's copy names the company as the shop's screens do.
-- Lines sold before this have none.
ALTER TABLE sale_items ADD COLUMN supplier text;
