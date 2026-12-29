-- Provider-confirmed finance snapshots only. The previous manual table is preserved as history.
CREATE TABLE omise_finance_transfers (
  provider_ref text NOT NULL, livemode boolean NOT NULL,
  status text NOT NULL CHECK(status IN ('PENDING','PROCESSING','PAID','FAILED','CANCELLED')),
  provider_created_at timestamptz NOT NULL, paid_at timestamptz,
  gross bigint NOT NULL CHECK(gross>0),fee bigint NOT NULL CHECK(fee>=0),fee_vat bigint NOT NULL CHECK(fee_vat>=0),deposited bigint NOT NULL CHECK(deposited>=0),
  recipient_ref text NOT NULL, bank_brand text NOT NULL DEFAULT '',last_checked_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(provider_ref,livemode), CHECK(gross=fee+fee_vat+deposited), CHECK(status<>'PAID' OR paid_at IS NOT NULL)
);
CREATE TABLE omise_charge_fees (
  provider_ref text NOT NULL,livemode boolean NOT NULL,gateway_payment_id uuid NOT NULL REFERENCES gateway_payments(id) ON DELETE CASCADE,
  amount bigint,fee bigint,fee_vat bigint,net bigint,paid_at timestamptz,verified_at timestamptz,last_checked_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(provider_ref,livemode),
  CHECK(verified_at IS NULL OR (amount IS NOT NULL AND fee IS NOT NULL AND fee_vat IS NOT NULL AND net IS NOT NULL AND amount>0 AND fee>=0 AND fee_vat>=0 AND net>=0 AND amount=fee+fee_vat+net AND paid_at IS NOT NULL))
);
CREATE TABLE omise_finance_sync (
  livemode boolean PRIMARY KEY, from_at timestamptz NOT NULL DEFAULT '1970-01-01T00:00:00Z',to_at timestamptz, page_offset integer NOT NULL DEFAULT 0 CHECK(page_offset>=0),
  expected_total integer, last_attempt_at timestamptz,last_success_at timestamptz,last_error text
);
CREATE INDEX omise_finance_transfers_pending ON omise_finance_transfers(livemode,last_checked_at) WHERE status NOT IN ('PAID','CANCELLED');

ALTER TABLE audit_logs ALTER COLUMN actor DROP NOT NULL;
ALTER TABLE audit_logs ADD CONSTRAINT audit_actor_or_source CHECK(actor IS NOT NULL OR (actor_type IN ('GATEWAY','SYSTEM') AND source_event IS NOT NULL));
