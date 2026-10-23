-- Factory barcodes are not used (owner, 2026-10-23): goods are scanned by the labels the app
-- prints, which carry the shop's own product code. The live shop had none bound when this was
-- written.
DROP TABLE barcode_refs;
ALTER TABLE products DROP COLUMN barcode;
