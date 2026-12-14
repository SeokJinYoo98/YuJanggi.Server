-- 출처 열이 없던 기존 관제 DB에만 1회 적용. 과거 기록은 원본 재집계 전까지 출처 미확인.
BEGIN;
ALTER TABLE monitor.errors
    ADD COLUMN origin text NOT NULL DEFAULT 'unknown' CHECK (origin IN ('receive', 'send', 'unknown')),
    DROP CONSTRAINT errors_pkey;
ALTER TABLE monitor.errors ALTER COLUMN origin DROP DEFAULT, ADD PRIMARY KEY (day, value, origin);
UPDATE monitor.errors SET meaning = '출처 미확인';
COMMIT;
