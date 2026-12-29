CREATE TABLE omise_transfers (
  id uuid PRIMARY KEY,
  transferred_on date NOT NULL,
  reference_no text NOT NULL CHECK(length(reference_no) BETWEEN 1 AND 100),
  gross integer NOT NULL CHECK(gross>0 AND gross<=1000000000),
  fee integer NOT NULL CHECK(fee>=0 AND fee<=1000000000),
  deposited integer NOT NULL CHECK(deposited>=0 AND deposited<=1000000000),
  note text NOT NULL DEFAULT '',
  evidence_id uuid NOT NULL REFERENCES evidence_files(id),
  actor uuid NOT NULL REFERENCES users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  cancelled_at timestamptz,
  cancelled_by uuid REFERENCES users(id),
  cancel_reason text
);
CREATE INDEX omise_transfers_date ON omise_transfers(transferred_on);
CREATE UNIQUE INDEX omise_transfers_reference_no_active ON omise_transfers(reference_no) WHERE cancelled_at IS NULL;
