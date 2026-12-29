-- Additive payment ledger. Existing monetary/stock/user columns are unchanged.
CREATE TABLE payment_attempts (
  id uuid PRIMARY KEY, actor uuid NOT NULL REFERENCES users(id),
  request_key uuid UNIQUE, method text NOT NULL CHECK(method IN ('เงินสด','พร้อมเพย์')),
  note text NOT NULL DEFAULT '', created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE payment_records (
  id uuid PRIMARY KEY, attempt_id uuid NOT NULL UNIQUE REFERENCES payment_attempts(id),
  amount integer NOT NULL CHECK(amount>0), method text NOT NULL CHECK(method IN ('เงินสด','พร้อมเพย์')),
  actor uuid NOT NULL REFERENCES users(id), evidence_id uuid REFERENCES evidence_files(id),
  source text NOT NULL CHECK(source IN ('received','sale','legacy_sale')),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sales ADD COLUMN payment_record_id uuid REFERENCES payment_records(id);
ALTER TABLE refunds ADD COLUMN payment_record_id uuid REFERENCES payment_records(id);
ALTER TABLE emergency_bills ADD COLUMN payment_record_id uuid REFERENCES payment_records(id);
CREATE TABLE payment_allocations (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  payment_id uuid NOT NULL REFERENCES payment_records(id),
  account text NOT NULL CHECK(account IN ('unallocated','sale','refund')),
  amount integer NOT NULL CHECK(amount<>0), sale_id uuid REFERENCES sales(id), refund_id uuid REFERENCES refunds(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK((account='unallocated' AND sale_id IS NULL AND refund_id IS NULL) OR
        (account='sale' AND sale_id IS NOT NULL AND refund_id IS NULL) OR
        (account='refund' AND sale_id IS NULL AND refund_id IS NOT NULL))
);
CREATE INDEX payment_allocation_record_idx ON payment_allocations(payment_id);
CREATE UNIQUE INDEX payment_sale_credit_idx ON payment_allocations(sale_id) WHERE account='sale' AND amount>0;
CREATE UNIQUE INDEX payment_refund_credit_idx ON payment_allocations(refund_id) WHERE account='refund' AND amount>0;

-- Historical sales prove their net receipt, not the original payment attempt/time.
INSERT INTO payment_attempts(id,actor,method,note,created_at)
  SELECT id,actor,method,'Imported from historical sale; original payment attempt unknown',created_at FROM sales;
INSERT INTO payment_records(id,attempt_id,amount,method,actor,source,created_at)
  SELECT id,id,total,method,actor,'legacy_sale',created_at FROM sales;
UPDATE sales SET payment_record_id=id;
INSERT INTO payment_allocations(payment_id,account,amount,created_at)
  SELECT id,'unallocated',amount,created_at FROM payment_records;
INSERT INTO payment_allocations(payment_id,account,amount,created_at)
  SELECT id,'unallocated',-total,created_at FROM sales;
INSERT INTO payment_allocations(payment_id,account,amount,sale_id,created_at)
  SELECT id,'sale',total,id,created_at FROM sales;
UPDATE refunds r SET payment_record_id=s.payment_record_id FROM sales s WHERE r.sale_id=s.id;
INSERT INTO payment_allocations(payment_id,account,amount,sale_id,created_at)
  SELECT payment_record_id,'sale',-amount,sale_id,created_at FROM refunds WHERE payment_record_id IS NOT NULL;
INSERT INTO payment_allocations(payment_id,account,amount,refund_id,created_at)
  SELECT payment_record_id,'refund',amount,id,created_at FROM refunds WHERE payment_record_id IS NOT NULL;
-- Standalone old refunds have no provable incoming payment; do not invent one.

CREATE FUNCTION payment_open_balance() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO payment_allocations(payment_id,account,amount,created_at) VALUES(NEW.id,'unallocated',NEW.amount,NEW.created_at);
  RETURN NEW;
END $$;
CREATE TRIGGER payment_open_balance AFTER INSERT ON payment_records FOR EACH ROW EXECUTE FUNCTION payment_open_balance();

CREATE FUNCTION sale_prepare_payment() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE p payment_records; available bigint;
BEGIN
  IF NEW.payment_record_id IS NULL THEN
    INSERT INTO payment_attempts(id,actor,method,created_at) VALUES(NEW.id,NEW.actor,NEW.method,NEW.created_at);
    INSERT INTO payment_records(id,attempt_id,amount,method,actor,source,created_at)
      VALUES(NEW.id,NEW.id,NEW.total,NEW.method,NEW.actor,'sale',NEW.created_at);
    NEW.payment_record_id:=NEW.id;
  END IF;
  SELECT * INTO p FROM payment_records WHERE id=NEW.payment_record_id FOR UPDATE;
  SELECT coalesce(sum(amount),0) INTO available FROM payment_allocations WHERE payment_id=p.id AND account='unallocated';
  IF p.id IS NULL OR p.method<>NEW.method OR available<NEW.total THEN
    RAISE EXCEPTION 'payment cannot fund sale' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER sale_prepare_payment BEFORE INSERT ON sales FOR EACH ROW EXECUTE FUNCTION sale_prepare_payment();
CREATE FUNCTION sale_allocate_payment() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO payment_allocations(payment_id,account,amount) VALUES(NEW.payment_record_id,'unallocated',-NEW.total);
  INSERT INTO payment_allocations(payment_id,account,amount,sale_id) VALUES(NEW.payment_record_id,'sale',NEW.total,NEW.id);
  RETURN NEW;
END $$;
CREATE TRIGGER sale_allocate_payment AFTER INSERT ON sales FOR EACH ROW EXECUTE FUNCTION sale_allocate_payment();

CREATE FUNCTION refund_prepare_payment() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE available bigint; original_payment uuid;
BEGIN
  IF NEW.sale_id IS NOT NULL THEN
    SELECT payment_record_id INTO original_payment FROM sales WHERE id=NEW.sale_id;
    IF NEW.payment_record_id IS NOT NULL AND NEW.payment_record_id<>original_payment THEN
      RAISE EXCEPTION 'refund payment does not match sale' USING ERRCODE='23514';
    END IF;
    NEW.payment_record_id:=original_payment;
  END IF;
  IF NEW.payment_record_id IS NULL THEN RETURN NEW; END IF;
  PERFORM 1 FROM payment_records WHERE id=NEW.payment_record_id FOR UPDATE;
  SELECT coalesce(sum(amount),0) INTO available FROM payment_allocations
    WHERE payment_id=NEW.payment_record_id AND
      ((NEW.sale_id IS NULL AND account='unallocated') OR (NEW.sale_id IS NOT NULL AND account='sale' AND sale_id=NEW.sale_id));
  IF available<NEW.amount THEN RAISE EXCEPTION 'refund exceeds available payment' USING ERRCODE='23514'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER refund_prepare_payment BEFORE INSERT ON refunds FOR EACH ROW EXECUTE FUNCTION refund_prepare_payment();
CREATE FUNCTION refund_allocate_payment() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.payment_record_id IS NOT NULL THEN
    INSERT INTO payment_allocations(payment_id,account,amount,sale_id)
      VALUES(NEW.payment_record_id,CASE WHEN NEW.sale_id IS NULL THEN 'unallocated' ELSE 'sale' END,-NEW.amount,NEW.sale_id);
    INSERT INTO payment_allocations(payment_id,account,amount,refund_id) VALUES(NEW.payment_record_id,'refund',NEW.amount,NEW.id);
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER refund_allocate_payment AFTER INSERT ON refunds FOR EACH ROW EXECUTE FUNCTION refund_allocate_payment();

CREATE FUNCTION payment_immutable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'payment ledger is append only' USING ERRCODE='23514'; END $$;
CREATE TRIGGER payment_attempt_immutable BEFORE UPDATE OR DELETE ON payment_attempts FOR EACH ROW EXECUTE FUNCTION payment_immutable();
CREATE TRIGGER payment_record_immutable BEFORE UPDATE OR DELETE ON payment_records FOR EACH ROW EXECUTE FUNCTION payment_immutable();
CREATE TRIGGER payment_allocation_immutable BEFORE UPDATE OR DELETE ON payment_allocations FOR EACH ROW EXECUTE FUNCTION payment_immutable();
