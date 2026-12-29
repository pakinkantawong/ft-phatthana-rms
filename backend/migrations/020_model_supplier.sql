-- The company a product (model) comes from, so labels and lists can name it (owner, 2026-10-22).
-- The product names in the shop's file are the companies' own model codes ("L-105"), which say
-- little without the company. A model imported from the file carries the company's code before
-- its own ("LG-L105"); one made in the app ("P0014") has none until somebody chooses it.
ALTER TABLE product_models ADD COLUMN supplier_id uuid REFERENCES suppliers(id);
UPDATE product_models m SET supplier_id=s.id FROM suppliers s
  WHERE m.id LIKE '%-%' AND s.code=split_part(m.id,'-',1);
