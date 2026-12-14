-- 집계 전용 데이터베이스에서 소유자가 최초 1회 실행
BEGIN;
CREATE ROLE yj_collector LOGIN;
CREATE ROLE yj_dashboard LOGIN;
CREATE SCHEMA monitor;
CREATE TABLE monitor.days (day date PRIMARY KEY);
CREATE TABLE monitor.errors (
    day date REFERENCES monitor.days ON DELETE CASCADE,
    value integer NOT NULL,
    origin text NOT NULL CHECK (origin IN ('receive', 'send', 'unknown')),
    meaning text NOT NULL,
    hits bigint NOT NULL CHECK (hits > 0),
    first_at timestamptz NOT NULL,
    last_at timestamptz NOT NULL,
    PRIMARY KEY (day, value, origin),
    CHECK (first_at <= last_at),
    CHECK ((first_at AT TIME ZONE 'Asia/Seoul')::date = day
       AND (last_at AT TIME ZONE 'Asia/Seoul')::date = day)
);
GRANT USAGE ON SCHEMA monitor TO yj_collector, yj_dashboard;
GRANT SELECT, INSERT, DELETE ON monitor.days TO yj_collector;
GRANT INSERT ON monitor.errors TO yj_collector;
GRANT SELECT ON monitor.days, monitor.errors TO yj_dashboard;
ALTER ROLE yj_dashboard SET default_transaction_read_only = on;
COMMIT;
