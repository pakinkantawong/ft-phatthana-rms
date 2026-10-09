-- Owner-friendly catalogue: remove products, let the server hand out codes, and keep one
-- photo per model. Additive: existing products, bills, stock and prices are not changed.

-- A removed product that still appears on bills or in history keeps its row (old documents
-- stay readable) but loses its stock rows, so it is hidden from selling and cannot move.
ALTER TABLE products ADD COLUMN deleted_at timestamptz;

-- Product codes for owners who do not want to invent one (P0001, P0002, ...).
CREATE SEQUENCE product_code_seq;

-- One small JPEG/PNG per model; every colour and size of the model shows it.
CREATE TABLE product_images (
  model_id text PRIMARY KEY REFERENCES product_models(id),
  sha256 text NOT NULL, mime text NOT NULL CHECK(mime IN ('image/jpeg','image/png')),
  bytes bytea NOT NULL, size integer NOT NULL CHECK(size>0 AND size<=524288),
  uploaded_by uuid NOT NULL REFERENCES users(id), updated_at timestamptz NOT NULL DEFAULT now()
);
