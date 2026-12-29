-- Only hashed event/owner metadata. No question, reply token or shop records stored here.
CREATE TABLE automation_ai_events (
 event_hash text PRIMARY KEY,
 owner_hash text NOT NULL,
 business_date date NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX automation_ai_events_owner_day ON automation_ai_events(owner_hash,business_date);
