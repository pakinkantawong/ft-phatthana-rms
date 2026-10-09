-- The shelf and the box are warned about separately. `threshold` stays the shelf's alert point
-- (refill the shelf from the box); `box_threshold` is the box's own (order more). Additive:
-- existing products start with the same number for both, new ones with 5.
ALTER TABLE products ADD COLUMN box_threshold integer NOT NULL DEFAULT 5 CHECK(box_threshold BETWEEN 0 AND 9999);
UPDATE products SET box_threshold=threshold;
