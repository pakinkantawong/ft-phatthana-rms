-- SE02 ERD-5 Product.Category: a product (model) can belong to one category, so the selling
-- and stock lists can be narrowed (school uniforms, sports equipment, ...). Additive only:
-- existing products simply have no category until the owner picks one.
CREATE TABLE product_categories (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  name text NOT NULL CHECK(length(trim(name)) BETWEEN 1 AND 40)
);
-- "กีฬา" and "กีฬา " or different letter case are the same category.
CREATE UNIQUE INDEX product_categories_name_idx ON product_categories(lower(name));
ALTER TABLE product_models ADD COLUMN category_id integer REFERENCES product_categories(id);
CREATE INDEX product_models_category_idx ON product_models(category_id);
