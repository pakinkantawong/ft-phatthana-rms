-- The daily round of SE02 v.3 (FR-27, FR-28). The round of a business day is closed by the system
-- at 17:00; it is then counted, and the manager confirms the count as a record of its own.
-- A count is a row of daily_closes (a new count is a new revision; earlier ones are kept);
-- the manager's confirmation is written on the count it confirms.
ALTER TABLE daily_closes ADD COLUMN confirmed_by uuid REFERENCES users(id);
ALTER TABLE daily_closes ADD COLUMN confirmed_at timestamptz;
ALTER TABLE daily_closes ADD CONSTRAINT daily_closes_confirmed_pair CHECK((confirmed_at IS NULL)=(confirmed_by IS NULL));
-- Nobody starts or closes a day by hand any more: the days follow the clock.
DROP TABLE business_days;
