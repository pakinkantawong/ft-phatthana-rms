-- Owner-approved LINE colleagues. Store a sender hash, never a raw LINE user ID/token.
CREATE TABLE automation_line_members (
 id uuid PRIMARY KEY,
 code text UNIQUE NOT NULL CHECK(code ~ '^[A-F0-9]{8}$'),
 user_hash text UNIQUE NOT NULL CHECK(length(user_hash)=64),
 display_name text NOT NULL CHECK(length(display_name) BETWEEN 1 AND 60),
 role text CHECK(role IN ('stock','manager')),
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','revoked')),
 created_at timestamptz NOT NULL DEFAULT now(),
 decided_at timestamptz,
 CHECK(status<>'approved' OR role IS NOT NULL)
);
CREATE TABLE automation_line_controls (
 event_hash text PRIMARY KEY CHECK(length(event_hash)=64),
 created_at timestamptz NOT NULL DEFAULT now()
);
