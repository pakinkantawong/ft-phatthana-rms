-- Integration credentials contain hashes only. Delivery metadata never changes shop records.
CREATE TABLE automation_tokens (
 id uuid PRIMARY KEY, name text NOT NULL, token_hash text UNIQUE NOT NULL,
 scopes text[] NOT NULL, expires_at timestamptz NOT NULL,
 revoked_at timestamptz, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE automation_deliveries (
 id uuid PRIMARY KEY, business_date date NOT NULL, destination text NOT NULL,
 retry_key uuid UNIQUE NOT NULL, payload jsonb NOT NULL,
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','sent')),
 created_at timestamptz NOT NULL DEFAULT now(), sent_at timestamptz,
 UNIQUE(business_date,destination)
);
