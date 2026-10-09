-- SE02 v.3 FR-34 .. FR-40 (ERD 3): QR payments through a payment gateway. A payment asked of the
-- gateway is a record of its own with its own status, apart from the bill: showing a QR is not
-- money received. Money is recorded only when the gateway's answer has been verified.
ALTER TABLE payment_records DROP CONSTRAINT payment_records_source_check;
ALTER TABLE payment_records ADD CONSTRAINT payment_records_source_check
  CHECK(source IN ('received','sale','legacy_sale','gateway'));
-- One payment asked of the gateway: the amount due for a cart, the references on both sides, the
-- QR and when it runs out. `intent` is what was being bought, so the bill can be made the moment
-- the money is confirmed. `payment_record_id` is the money, once confirmed; `sale_id` the bill.
CREATE TABLE gateway_payments (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  provider text NOT NULL, internal_ref text NOT NULL UNIQUE, provider_ref text,
  amount integer NOT NULL CHECK(amount>0), currency text NOT NULL DEFAULT 'THB' CHECK(currency='THB'),
  qr_payload text,
  status text NOT NULL DEFAULT 'PENDING' CHECK(status IN ('PENDING','SUCCEEDED','FAILED','EXPIRED','CANCELLED','UNKNOWN')),
  expires_at timestamptz NOT NULL, paid_at timestamptz, last_checked_at timestamptz, closed_at timestamptz,
  created_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now(),
  intent jsonb NOT NULL, problem text, sale_error text,
  payment_record_id uuid UNIQUE REFERENCES payment_records(id), sale_id uuid REFERENCES sales(id),
  replaces uuid REFERENCES gateway_payments(id),
  UNIQUE(provider,provider_ref),
  CHECK((status='SUCCEEDED')=(payment_record_id IS NOT NULL)), CHECK((status='SUCCEEDED')=(paid_at IS NOT NULL))
);
CREATE INDEX gateway_payments_status_idx ON gateway_payments(status);
CREATE INDEX gateway_payments_creator_idx ON gateway_payments(created_by,created_at DESC);
-- Every answer about a payment, as it arrived: a notification from the gateway or the reply to a
-- status check. Kept whether or not it was believed, with why.
CREATE TABLE payment_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, gateway_payment_id uuid REFERENCES gateway_payments(id),
  provider text NOT NULL, provider_event_id text, source text NOT NULL CHECK(source IN ('webhook','inquiry')),
  event_type text NOT NULL, received_at timestamptz NOT NULL DEFAULT now(),
  verification text NOT NULL CHECK(verification IN ('VERIFIED','BAD_SIGNATURE','BAD_FORMAT','UNKNOWN_REFERENCE','AMOUNT_MISMATCH','NO_ANSWER')),
  processing text NOT NULL CHECK(processing IN ('APPLIED','DUPLICATE','ALREADY_PAID','STALE','IGNORED','REJECTED')),
  detail jsonb NOT NULL DEFAULT '{}'
);
CREATE INDEX payment_events_payment_idx ON payment_events(gateway_payment_id);
CREATE INDEX payment_events_event_idx ON payment_events(provider,provider_event_id);
-- The activity record says who acted: a person, the system, or the gateway (ERD 1: ActorType).
ALTER TABLE audit_logs ADD COLUMN actor_type text NOT NULL DEFAULT 'USER' CHECK(actor_type IN ('USER','SYSTEM','GATEWAY'));
ALTER TABLE audit_logs ADD COLUMN source_event text;
-- The simulator's own book. It stands in for the bank's side until a provider is chosen, and is
-- not read when a real gateway is connected.
CREATE TABLE gateway_simulator_orders (
  provider_ref text PRIMARY KEY, internal_ref text NOT NULL UNIQUE, amount integer NOT NULL CHECK(amount>0),
  status text NOT NULL DEFAULT 'PENDING' CHECK(status IN ('PENDING','PAID','FAILED')),
  expires_at timestamptz NOT NULL, paid_at timestamptz, last_event jsonb, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE gateway_simulator_state (one boolean PRIMARY KEY DEFAULT true CHECK(one), offline boolean NOT NULL DEFAULT false);
INSERT INTO gateway_simulator_state DEFAULT VALUES;
