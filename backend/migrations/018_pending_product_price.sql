-- An unpriced product awaits a manager; existing products and prices are unchanged.
ALTER TABLE products ALTER COLUMN price DROP NOT NULL;
ALTER TABLE products ADD COLUMN price_confirmed boolean NOT NULL DEFAULT true;
