-- SE02 v.3 FR-29, FR-30 (ERD 1: WeeklySummary; ERD 3: CashMovement, Compensation).
-- The shop's week ends on Saturday. After the Saturday round is closed and counted, the drawer
-- keeps its change fund (10,000 baht) and what is above it is handed to the manager: one drawer
-- entry, made once. The manager confirms having received it, takes back what they paid for the
-- shop from their own pocket out of that money, and deposits the rest: neither of those touches
-- the drawer again. Nothing here is erased: a wrong record is cancelled and stays on file.
CREATE TABLE weekly_summaries (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  week_start date NOT NULL CHECK(extract(dow FROM week_start)=0), week_end date NOT NULL,
  -- The week's figures as they stood when the money was handed over.
  total_sales bigint NOT NULL, total_cost bigint NOT NULL, gross_profit bigint NOT NULL,
  drawer_cash integer NOT NULL, change_fund integer NOT NULL CHECK(change_fund>=0),
  expected_handover integer NOT NULL CHECK(expected_handover>=0),
  handed_amount integer NOT NULL CHECK(handed_amount>=0),
  receiver_name text NOT NULL CHECK(length(trim(receiver_name))>0), note text NOT NULL DEFAULT '',
  handed_by uuid NOT NULL REFERENCES users(id), handed_at timestamptz NOT NULL DEFAULT now(), business_date date NOT NULL,
  confirmed_by uuid REFERENCES users(id), confirmed_at timestamptz,
  cancelled_by uuid REFERENCES users(id), cancelled_at timestamptz, cancel_reason text,
  CHECK(week_end=week_start+6), CHECK((confirmed_at IS NULL)=(confirmed_by IS NULL)),
  CHECK((cancelled_at IS NULL)=(cancelled_by IS NULL))
);
-- One handover stands for a week; a cancelled one stays beside it.
CREATE UNIQUE INDEX weekly_summaries_standing_idx ON weekly_summaries(week_start) WHERE cancelled_at IS NULL;
-- Money of a handover that the manager put in the bank.
CREATE TABLE bank_deposits (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  weekly_summary_id uuid NOT NULL REFERENCES weekly_summaries(id),
  amount integer NOT NULL CHECK(amount>0), deposited_on date NOT NULL,
  reference_no text NOT NULL DEFAULT '', note text NOT NULL DEFAULT '', evidence_id uuid REFERENCES evidence_files(id),
  recorded_by uuid NOT NULL REFERENCES users(id), recorded_at timestamptz NOT NULL DEFAULT now(),
  cancelled_by uuid REFERENCES users(id), cancelled_at timestamptz, cancel_reason text,
  CHECK((cancelled_at IS NULL)=(cancelled_by IS NULL))
);
CREATE INDEX bank_deposits_week_idx ON bank_deposits(weekly_summary_id);
-- What the manager paid for the shop is given back out of a handover: the outstanding amount
-- goes down, the drawer is not touched and no refund to the customer is recorded a second time.
ALTER TABLE manager_settlements DROP CONSTRAINT manager_settlements_paid_from_check;
ALTER TABLE manager_settlements ADD CONSTRAINT manager_settlements_paid_from_check
  CHECK(paid_from IN ('drawer','transfer','handover'));
ALTER TABLE manager_settlements ADD COLUMN weekly_summary_id uuid REFERENCES weekly_summaries(id);
ALTER TABLE manager_settlements ADD CONSTRAINT manager_settlements_handover_check
  CHECK((paid_from='handover')=(weekly_summary_id IS NOT NULL));
-- A drawer entry that is the week's handover, or real money put in to bring the change fund back up.
ALTER TABLE cash_movements ADD COLUMN kind text CHECK(kind IN ('HANDOVER','TOP_UP'));
