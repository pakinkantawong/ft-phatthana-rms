-- The shop's PromptPay QR as text, read from the picture the manager attaches. Each transfer's QR
-- is made from it with the amount to pay inside. A QR set before this has none (NULL).
ALTER TABLE store_qrs ADD COLUMN payload text CHECK(length(payload) BETWEEN 20 AND 512);
