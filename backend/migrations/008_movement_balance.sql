-- Every stock movement also records what was left in that place right after it, so a sale can
-- be checked line by line: this much went out, this much remained. Additive: movements made
-- before this migration keep an empty balance.
ALTER TABLE movements ADD COLUMN balance integer CHECK(balance>=0);
-- Every writer changes the stock row first and inserts the movement next, in one transaction,
-- so the stock row read here is the balance after the movement.
CREATE FUNCTION movement_balance() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  SELECT quantity INTO NEW.balance FROM stock WHERE product_id=NEW.product_id AND location=NEW.location;
  RETURN NEW;
END $$;
CREATE TRIGGER movement_balance BEFORE INSERT ON movements FOR EACH ROW EXECUTE FUNCTION movement_balance();
-- A bill's lines are matched to their movements by the bill number.
CREATE INDEX movements_reference_idx ON movements(reference);
