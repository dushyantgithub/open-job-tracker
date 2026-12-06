ALTER TABLE requests ADD COLUMN purpose TEXT NOT NULL DEFAULT 'application';
ALTER TABLE requests ADD COLUMN job_ids TEXT;
