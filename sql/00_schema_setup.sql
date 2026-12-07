-- TEDW Group 4 - Student Accounts: Assessment and Payments
-- 00_schema_setup.sql: Creates cleaning functions, staging, intermediate, reject, audit, and mart tables.
-- Safe to re-run (idempotent DDL).

\set ON_ERROR_STOP on
SET client_min_messages = warning;

BEGIN;

-- ============================================================================
-- 1. Helper Cleaning Functions in schema int
-- ============================================================================

-- Standardize student_id: trimmed, uppercase, must match ^S[0-9]{7}$ (returns NULL if invalid)
CREATE OR REPLACE FUNCTION int.clean_student_id(raw_val text)
RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    cleaned text;
BEGIN
    IF raw_val IS NULL THEN
        RETURN NULL;
    END IF;
    cleaned := UPPER(BTRIM(raw_val));
    IF cleaned ~ '^S[0-9]{7}$' THEN
        RETURN cleaned;
    END IF;
    RETURN NULL;
END;
$$;

-- Standardize academic_term to class standard (2025-1, 2025-2, 2025-3)
CREATE OR REPLACE FUNCTION int.clean_term_code(raw_val text)
RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    cleaned text;
BEGIN
    IF raw_val IS NULL THEN
        RETURN NULL;
    END IF;
    cleaned := BTRIM(raw_val);
    CASE
        WHEN cleaned IN ('2025-1', '1st Semester 2025-2026', 'AY2025-26 S1', '2025-2026 1st Sem') THEN
            RETURN '2025-1';
        WHEN cleaned IN ('2025-2', '2nd Semester 2025-2026', 'AY2025-26 S2', '2025-2026 2nd Sem') THEN
            RETURN '2025-2';
        WHEN cleaned IN ('2025-3', 'Special Term 2025-2026', 'AY2025-26 S3', '2025-2026 Special Term') THEN
            RETURN '2025-3';
        ELSE
            RETURN NULL;
    END CASE;
END;
$$;

-- Clean peso money strings (strips 'PHP', 'P', whitespace, commas); returns NULL if non-numeric
CREATE OR REPLACE FUNCTION int.clean_money(raw_val text)
RETURNS numeric(12,2)
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    cleaned text;
BEGIN
    IF raw_val IS NULL OR BTRIM(raw_val) = '' THEN
        RETURN NULL;
    END IF;
    cleaned := BTRIM(raw_val);
    cleaned := REGEXP_REPLACE(cleaned, '^(PHP|P)\s*', '', 'i');
    cleaned := REPLACE(cleaned, ',', '');
    cleaned := BTRIM(cleaned);
    IF cleaned ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
        RETURN ROUND(cleaned::numeric, 2);
    END IF;
    RETURN NULL;
END;
$$;

-- Parse multi-format dates (YYYY-MM-DD, DD-Mon-YYYY, MM/DD/YYYY)
CREATE OR REPLACE FUNCTION int.parse_flex_date(raw_val text)
RETURNS date
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    cleaned text;
BEGIN
    IF raw_val IS NULL OR BTRIM(raw_val) = '' THEN
        RETURN NULL;
    END IF;
    cleaned := BTRIM(raw_val);
    IF cleaned ~ '^\d{4}-\d{2}-\d{2}$' THEN
        RETURN TO_DATE(cleaned, 'YYYY-MM-DD');
    ELSIF cleaned ~ '^\d{2}-[A-Za-z]{3}-\d{4}$' THEN
        RETURN TO_DATE(cleaned, 'DD-Mon-YYYY');
    ELSIF cleaned ~ '^\d{2}/\d{2}/\d{4}$' THEN
        RETURN TO_DATE(cleaned, 'MM/DD/YYYY');
    END IF;
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

-- Parse multi-format timestamps (YYYY-MM-DD HH24:MI:SS, DD-Mon-YYYY HH24:MI(:SS), MM/DD/YYYY HH24:MI(:SS))
CREATE OR REPLACE FUNCTION int.parse_flex_timestamp(raw_val text)
RETURNS timestamp
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    cleaned text;
BEGIN
    IF raw_val IS NULL OR BTRIM(raw_val) = '' THEN
        RETURN NULL;
    END IF;
    cleaned := BTRIM(raw_val);
    IF cleaned ~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$' THEN
        RETURN TO_TIMESTAMP(cleaned, 'YYYY-MM-DD HH24:MI:SS')::timestamp;
    ELSIF cleaned ~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$' THEN
        RETURN TO_TIMESTAMP(cleaned, 'YYYY-MM-DD HH24:MI')::timestamp;
    ELSIF cleaned ~ '^\d{2}/\d{2}/\d{4} \d{2}:\d{2}:\d{2}$' THEN
        RETURN TO_TIMESTAMP(cleaned, 'MM/DD/YYYY HH24:MI:SS')::timestamp;
    ELSIF cleaned ~ '^\d{2}/\d{2}/\d{4} \d{2}:\d{2}$' THEN
        RETURN TO_TIMESTAMP(cleaned, 'MM/DD/YYYY HH24:MI')::timestamp;
    ELSIF cleaned ~ '^\d{2}-[A-Za-z]{3}-\d{4} \d{2}:\d{2}:\d{2}$' THEN
        RETURN TO_TIMESTAMP(cleaned, 'DD-Mon-YYYY HH24:MI:SS')::timestamp;
    ELSIF cleaned ~ '^\d{2}-[A-Za-z]{3}-\d{4} \d{2}:\d{2}$' THEN
        RETURN TO_TIMESTAMP(cleaned, 'DD-Mon-YYYY HH24:MI')::timestamp;
    ELSIF cleaned ~ '^\d{4}-\d{2}-\d{2}$' THEN
        RETURN TO_DATE(cleaned, 'YYYY-MM-DD')::timestamp;
    END IF;
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

-- ============================================================================
-- 2. Staging Tables (schema stg): 1-to-1 raw text copies of src tables
-- ============================================================================

CREATE TABLE IF NOT EXISTS stg.stg_assessments (
    assessment_id text,
    student_id    text,
    academic_term text,
    assessed_on   text,
    units         text,
    tuition       text,
    misc_fees     text,
    discount      text,
    total_due     text,
    due_date      text,
    updated_at    text,
    staged_at     timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS stg.stg_payments (
    payment_id    text,
    student_id    text,
    academic_term text,
    paid_at       text,
    amount        text,
    channel       text,
    updated_at    text,
    staged_at     timestamptz NOT NULL DEFAULT now()
);

-- ============================================================================
-- 3. Intermediate Tables (schema int)
-- ============================================================================

CREATE TABLE IF NOT EXISTS int.int_assessments_clean (
    assessment_id        text PRIMARY KEY,
    student_id           text NOT NULL,
    term_code            text NOT NULL,
    student_key          integer NOT NULL,
    term_key             integer NOT NULL,
    assessed_on          date NOT NULL,
    due_date             date NOT NULL,
    units                smallint NOT NULL,
    tuition              numeric(12,2) NOT NULL,
    misc_fees            numeric(12,2) NOT NULL,
    discount             numeric(12,2) NOT NULL,
    raw_total_due        numeric(12,2) NOT NULL,
    amount_due           numeric(12,2) NOT NULL,
    was_total_recomputed boolean NOT NULL DEFAULT false,
    updated_at           timestamp NOT NULL
);

CREATE TABLE IF NOT EXISTS int.int_payments_clean (
    payment_id    text PRIMARY KEY,
    assessment_id text NOT NULL,
    student_id    text NOT NULL,
    term_code     text NOT NULL,
    student_key   integer NOT NULL,
    term_key      integer NOT NULL,
    paid_at       timestamp NOT NULL,
    paid_date     date NOT NULL,
    amount        numeric(12,2) NOT NULL,
    channel_code  text NOT NULL,
    updated_at    timestamp NOT NULL
);

-- ============================================================================
-- 4. Reject Tables (schema rej)
-- ============================================================================

CREATE TABLE IF NOT EXISTS rej.rej_assessments (
    reject_id         serial PRIMARY KEY,
    load_id           integer,
    rejected_at       timestamptz NOT NULL DEFAULT now(),
    reject_reason     text NOT NULL,
    raw_assessment_id text,
    raw_student_id    text,
    raw_academic_term text,
    raw_assessed_on   text,
    raw_units         text,
    raw_tuition       text,
    raw_misc_fees     text,
    raw_discount      text,
    raw_total_due     text,
    raw_due_date      text,
    raw_updated_at    text
);

CREATE TABLE IF NOT EXISTS rej.rej_payments (
    reject_id         serial PRIMARY KEY,
    load_id           integer,
    rejected_at       timestamptz NOT NULL DEFAULT now(),
    reject_reason     text NOT NULL,
    raw_payment_id    text,
    raw_student_id    text,
    raw_academic_term text,
    raw_paid_at       text,
    raw_amount        text,
    raw_channel       text,
    raw_updated_at    text,
    parsed_amount     numeric(12,2),
    UNIQUE (raw_payment_id, reject_reason)
);

-- ============================================================================
-- 5. Audit & Governance Tables (schema audit)
-- ============================================================================

CREATE TABLE IF NOT EXISTS audit.watermarks (
    table_name    text PRIMARY KEY,
    watermark_ts  timestamp NOT NULL,
    updated_at    timestamptz NOT NULL DEFAULT now()
);

INSERT INTO audit.watermarks (table_name, watermark_ts)
VALUES ('src.payments', TIMESTAMP '1900-01-01 00:00:00')
ON CONFLICT (table_name) DO NOTHING;

CREATE TABLE IF NOT EXISTS audit.load_log (
    load_id                      serial PRIMARY KEY,
    load_type                    text NOT NULL,
    load_date                    date NOT NULL,
    started_at                   timestamptz NOT NULL DEFAULT now(),
    finished_at                  timestamptz,
    watermark_before             timestamp,
    watermark_after              timestamp,
    src_assessments_rows         integer,
    stg_assessments_rows         integer,
    assessments_dups_removed     integer,
    assessments_rejected         integer,
    assessments_loaded           integer,
    src_payments_rows            integer,
    stg_payments_rows            integer,
    payments_dups_removed        integer,
    payments_rejected            integer,
    payments_loaded              integer,
    payments_delta_picked_up     integer,
    payments_inserted            integer,
    payments_updated             integer,
    src_payments_numeric_pesos   numeric(14,2),
    loaded_payments_pesos        numeric(14,2),
    rejected_payments_pesos      numeric(14,2),
    dup_payments_pesos           numeric(14,2),
    notes                        text
);

CREATE TABLE IF NOT EXISTS audit.cleaning_rule_metrics (
    metric_id            serial PRIMARY KEY,
    load_id              integer NOT NULL REFERENCES audit.load_log (load_id),
    table_name           text NOT NULL,
    rule_name            text NOT NULL,
    problem_description  text NOT NULL,
    action_taken         text NOT NULL,
    rows_affected        integer NOT NULL,
    recorded_at          timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit.test_results (
    test_id         serial PRIMARY KEY,
    load_id         integer,
    test_category   text NOT NULL,
    test_name       text NOT NULL,
    status          text NOT NULL,
    expected_value  text,
    actual_value    text,
    details         text,
    run_at          timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit.freshness_alerts (
    alert_id           serial PRIMARY KEY,
    load_id            integer NOT NULL REFERENCES audit.load_log (load_id),
    load_date          date NOT NULL,
    channel_code       text NOT NULL,
    newest_payment_at  timestamp,
    days_since_last    integer NOT NULL,
    threshold_days     integer NOT NULL DEFAULT 14,
    is_stale           boolean NOT NULL,
    recorded_at        timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit.expected_source_columns (
    table_name       text NOT NULL,
    ordinal_position integer NOT NULL,
    column_name      text NOT NULL,
    data_type        text NOT NULL,
    PRIMARY KEY (table_name, column_name)
);

DELETE FROM audit.expected_source_columns;
INSERT INTO audit.expected_source_columns (table_name, ordinal_position, column_name, data_type) VALUES
('assessments', 1,  'assessment_id', 'text'),
('assessments', 2,  'student_id',    'text'),
('assessments', 3,  'academic_term', 'text'),
('assessments', 4,  'assessed_on',   'text'),
('assessments', 5,  'units',         'text'),
('assessments', 6,  'tuition',       'text'),
('assessments', 7,  'misc_fees',     'text'),
('assessments', 8,  'discount',      'text'),
('assessments', 9,  'total_due',     'text'),
('assessments', 10, 'due_date',      'text'),
('assessments', 11, 'updated_at',    'text'),
('payments', 1, 'payment_id',    'text'),
('payments', 2, 'student_id',    'text'),
('payments', 3, 'academic_term', 'text'),
('payments', 4, 'paid_at',       'text'),
('payments', 5, 'amount',        'text'),
('payments', 6, 'channel',       'text'),
('payments', 7, 'updated_at',    'text');

-- ============================================================================
-- 6. Mart Dimensions & Facts (schema mart)
-- ============================================================================

-- Office-specific conformed small dimension: payment channel (SCD Type 1)
CREATE TABLE IF NOT EXISTS mart.dim_channel (
    channel_key   integer PRIMARY KEY,
    channel_code  text NOT NULL UNIQUE,
    channel_name  text NOT NULL,
    channel_type  text NOT NULL
);

INSERT INTO mart.dim_channel (channel_key, channel_code, channel_name, channel_type) VALUES
(-1, 'NONE',    'Unknown / Not Applicable', 'None'),
( 1, 'CASHIER', 'University Cashier Window', 'On-Campus'),
( 2, 'ONLINE',  'Online Payment Portal',     'Digital'),
( 3, 'BANK',    'Partner Bank Over-the-Counter / Bills Pay', 'External Bank')
ON CONFLICT (channel_key) DO UPDATE
SET channel_code = EXCLUDED.channel_code,
    channel_name = EXCLUDED.channel_name,
    channel_type = EXCLUDED.channel_type;

-- Underlying transaction fact: one row per valid official receipt
CREATE TABLE IF NOT EXISTS mart.fct_payment (
    payment_key     bigserial PRIMARY KEY,
    payment_id      text NOT NULL UNIQUE, -- degenerate dimension (official receipt)
    assessment_id   text NOT NULL,        -- links payment cleanly to fct_term_bill even across SCD2 program shifts
    student_key     integer NOT NULL REFERENCES shared.dim_student (student_key),
    term_key        integer NOT NULL REFERENCES shared.dim_term (term_key),
    paid_date_key   integer NOT NULL REFERENCES shared.dim_date (date_key),
    channel_key     integer NOT NULL REFERENCES mart.dim_channel (channel_key),
    paid_at         timestamp NOT NULL,
    amount          numeric(12,2) NOT NULL CHECK (amount > 0),
    updated_at      timestamp NOT NULL,
    created_load_id integer,
    updated_load_id integer
);

-- Primary mart fact: Accumulating snapshot (one row per student per term bill)
CREATE TABLE IF NOT EXISTS mart.fct_term_bill (
    term_bill_key           bigserial PRIMARY KEY,
    assessment_id           text NOT NULL UNIQUE, -- degenerate dimension
    student_key             integer NOT NULL REFERENCES shared.dim_student (student_key),
    term_key                integer NOT NULL REFERENCES shared.dim_term (term_key),
    assessed_date_key       integer NOT NULL REFERENCES shared.dim_date (date_key),
    due_date_key            integer NOT NULL REFERENCES shared.dim_date (date_key),
    first_payment_date_key  integer REFERENCES shared.dim_date (date_key),
    last_payment_date_key   integer REFERENCES shared.dim_date (date_key),
    fully_paid_date_key     integer REFERENCES shared.dim_date (date_key),
    units                   smallint NOT NULL,
    tuition                 numeric(12,2) NOT NULL,
    misc_fees               numeric(12,2) NOT NULL,
    discount                numeric(12,2) NOT NULL,
    amount_due              numeric(12,2) NOT NULL CHECK (amount_due >= 0),
    amount_paid             numeric(12,2) NOT NULL DEFAULT 0 CHECK (amount_paid >= 0),
    balance                 numeric(12,2) NOT NULL,
    payment_count           integer NOT NULL DEFAULT 0,
    days_to_full_payment    integer, -- NULL until fully paid
    payment_status          text NOT NULL CHECK (payment_status IN ('Unpaid', 'Partly Paid', 'Fully Paid')),
    is_fully_paid           boolean NOT NULL DEFAULT false,
    updated_at              timestamp NOT NULL,
    UNIQUE (student_key, term_key)
);

COMMIT;
\echo 'Schema setup completed.'