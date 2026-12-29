-- Signing in uses a numeric employee code and a 6-digit secret. A secret that short needs a
-- per-account brake: five wrong tries in a row lock the account for five minutes. Additive:
-- accounts that still have a name and a long password keep working until the manager changes them.
ALTER TABLE users ADD COLUMN failed_logins integer NOT NULL DEFAULT 0 CHECK(failed_logins BETWEEN 0 AND 5);
ALTER TABLE users ADD COLUMN locked_until timestamptz;
