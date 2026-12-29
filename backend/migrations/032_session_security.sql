-- Additive upgrade. Old Bearer sessions have no csrf_token and require a new login.
ALTER TABLE sessions ADD COLUMN created_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE sessions ADD COLUMN last_seen_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE sessions ADD COLUMN csrf_token text;
CREATE TABLE login_failures (
  key_hash text PRIMARY KEY,
  user_id uuid REFERENCES users(id),
  attempts integer NOT NULL CHECK(attempts BETWEEN 1 AND 5),
  window_started_at timestamptz NOT NULL
);
CREATE INDEX login_failures_user ON login_failures(user_id);
