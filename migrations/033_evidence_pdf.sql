ALTER TABLE evidence_files DROP CONSTRAINT evidence_files_mime_check;
ALTER TABLE evidence_files ADD CONSTRAINT evidence_files_mime_check CHECK(mime IN ('image/jpeg','image/png','application/pdf'));
ALTER TABLE evidence_files DROP CONSTRAINT evidence_files_size_check;
ALTER TABLE evidence_files ADD CONSTRAINT evidence_files_size_check CHECK(size>0 AND size<=5242880);
