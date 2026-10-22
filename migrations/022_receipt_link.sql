-- The customer's copy of a bill, on their own phone (owner, 2026-10-22): the shop prints nothing.
-- A bill shows a QR code of a link with this random token; the link shows that bill alone, to
-- anyone who has it, without signing in. 32 hex characters cannot be guessed.
ALTER TABLE sales ADD COLUMN receipt_token text UNIQUE;
UPDATE sales SET receipt_token=replace(gen_random_uuid()::text,'-','') WHERE receipt_token IS NULL;
ALTER TABLE sales ALTER COLUMN receipt_token SET DEFAULT replace(gen_random_uuid()::text,'-','');
ALTER TABLE sales ALTER COLUMN receipt_token SET NOT NULL;
