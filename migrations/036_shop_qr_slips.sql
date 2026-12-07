-- SRS T02 v1.0 (7 Dec 2026), scope decision of 5–6 Dec: money by transfer comes through the
-- shop's own QR image, and a person checks the customer's slip before the money is counted. No
-- payment gateway or bank is asked (F-08, BR-13, BR-14). The gateway's tables stay as history.

-- FR-08.01: the shop's QR, set by the manager, with its history. One is in use at a time.
CREATE TABLE store_qrs (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  image_id uuid NOT NULL REFERENCES evidence_files(id),
  receiver_name text NOT NULL CHECK(length(trim(receiver_name)) BETWEEN 1 AND 120),
  account_text text NOT NULL DEFAULT '' CHECK(length(account_text)<=120),
  active boolean NOT NULL DEFAULT true,
  created_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now(),
  retired_by uuid REFERENCES users(id), retired_at timestamptz,
  CHECK(active = (retired_at IS NULL)), CHECK((retired_at IS NULL) = (retired_by IS NULL))
);
CREATE UNIQUE INDEX store_qrs_one_in_use ON store_qrs((true)) WHERE active;

-- FR-08.02–FR-08.15: one transfer asked of a customer, for exactly what a cart comes to or what
-- an exchange's difference is. Its status is apart from the sale's (FR-08.06): a QR shown or a
-- slip attached is not money (FR-08.07); money is recorded only when a person confirms a slip.
CREATE TABLE transfer_payments (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  reference text UNIQUE NOT NULL,
  amount integer NOT NULL CHECK(amount>0),
  status text NOT NULL DEFAULT 'AWAITING_SLIP'
    CHECK(status IN ('AWAITING_SLIP','TO_REVIEW','NEEDS_FIX','CONFIRMED','CANCELLED')),
  store_qr_id uuid NOT NULL REFERENCES store_qrs(id),
  intent jsonb NOT NULL,
  exchange_id uuid REFERENCES exchanges(id),
  -- The round the transfer was started in: a confirmation in a later round is an adjustment of it.
  business_date date NOT NULL,
  created_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now(),
  confirmed_by uuid REFERENCES users(id), confirmed_at timestamptz,
  cancelled_by uuid REFERENCES users(id), cancelled_at timestamptz, cancel_reason text,
  payment_record_id uuid UNIQUE REFERENCES payment_records(id),
  sale_id uuid REFERENCES sales(id),
  sale_error text,
  CHECK((status='CONFIRMED') = (payment_record_id IS NOT NULL)),
  CHECK((status='CONFIRMED') = (confirmed_at IS NOT NULL)),
  CHECK((status='CANCELLED') = (cancelled_at IS NOT NULL))
);
CREATE INDEX transfer_payments_open ON transfer_payments(status) WHERE status IN ('AWAITING_SLIP','TO_REVIEW','NEEDS_FIX');
CREATE INDEX transfer_payments_exchange ON transfer_payments(exchange_id) WHERE exchange_id IS NOT NULL;

-- FR-08.03–FR-08.05, FR-08.09, FR-08.16: each slip attached, with what the person read from it
-- and the result of their check. A new slip keeps the old one and its result.
CREATE TABLE transfer_slips (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  transfer_id uuid NOT NULL REFERENCES transfer_payments(id),
  evidence_id uuid NOT NULL REFERENCES evidence_files(id),
  sha256 text NOT NULL CHECK(sha256 ~ '^[0-9a-f]{64}$'),
  amount integer NOT NULL CHECK(amount>0),
  transferred_at timestamptz NOT NULL,
  reference_no text NOT NULL DEFAULT '' CHECK(length(reference_no)<=80),
  uploaded_by uuid NOT NULL REFERENCES users(id), uploaded_at timestamptz NOT NULL DEFAULT now(),
  result text NOT NULL DEFAULT 'PENDING' CHECK(result IN ('PENDING','PASS','FAIL','REPLACED')),
  checks jsonb,
  checked_by uuid REFERENCES users(id), checked_at timestamptz, reason text,
  CHECK((result IN ('PASS','FAIL')) = (checked_at IS NOT NULL)),
  CHECK(result<>'FAIL' OR length(trim(coalesce(reason,'')))>0)
);
CREATE INDEX transfer_slips_transfer ON transfer_slips(transfer_id);
-- The same file confirms money once: a slip used to confirm one transfer cannot confirm another.
CREATE UNIQUE INDEX transfer_slips_one_pass_per_file ON transfer_slips(sha256) WHERE result='PASS';

ALTER TABLE payment_records DROP CONSTRAINT payment_records_source_check;
ALTER TABLE payment_records ADD CONSTRAINT payment_records_source_check
  CHECK(source IN ('received','sale','legacy_sale','gateway','transfer'));

-- FR-06.07, BRL-07: a transfer confirmed after its round closed does not rewrite that round; it is
-- an adjustment referring to it, for the manager to approve.
CREATE TABLE close_adjustments (
  id uuid PRIMARY KEY, number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  business_date date NOT NULL,
  source_type text NOT NULL CHECK(source_type IN ('transfer')),
  source_id uuid NOT NULL,
  amount integer NOT NULL CHECK(amount>0),
  method text NOT NULL CHECK(method IN ('เงินสด','พร้อมเพย์')),
  status text NOT NULL DEFAULT 'PENDING' CHECK(status IN ('PENDING','APPROVED')),
  created_by uuid NOT NULL REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now(),
  decided_by uuid REFERENCES users(id), decided_at timestamptz,
  UNIQUE(source_type, source_id),
  CHECK((status='APPROVED') = (decided_at IS NOT NULL))
);

-- DR-04, DR-05 (TBD-03): what the shop tells its people about the personal data it keeps. The text
-- is a draft until the shop confirms it; each version is kept, and each person's acknowledgement.
CREATE TABLE privacy_notices (
  version integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  body text NOT NULL CHECK(length(trim(body)) BETWEEN 1 AND 4000),
  created_by uuid REFERENCES users(id), created_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO privacy_notices(body) VALUES (
'ข้อความร่าง (รอร้านยืนยันตาม TBD-03)

ร้าน F.T. พัฒนา เก็บข้อมูลต่อไปนี้ในระบบ เพื่อใช้ขาย ดูแลสินค้า และตรวจสอบการเงินของร้านเท่านั้น
• ข้อมูลบัญชีผู้ใช้: รหัสพนักงาน ชื่อ บทบาท และประวัติการทำรายการ
• รูปหลักฐาน เช่น สลิปการโอนของลูกค้า ซึ่งอาจมีชื่อและเลขบัญชีบางส่วน

ผู้มีสิทธิ์ดู: พนักงานเห็นรูปหลักฐานที่ตนแนบ ผู้จัดการเห็นทุกรายการตามหน้าที่
ระยะเวลาเก็บ: รอร้านกำหนด
ติดต่อผู้รับผิดชอบ: ผู้จัดการร้าน');
ALTER TABLE users ADD COLUMN privacy_version integer REFERENCES privacy_notices(version);
ALTER TABLE users ADD COLUMN privacy_ack_at timestamptz;
