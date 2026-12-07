-- TEDW Group 4 - Student Accounts: Assessment and Payments

\set ON_ERROR_STOP on
SET client_min_messages = warning;

-- 1. Execute the Automated Data Quality Tests & Log to the audit.test_results
DO $$
DECLARE
    v_load_id integer;
    v_cnt     integer;
    v_diff    numeric(14,2);
    v_stale   text;
BEGIN
    SELECT MAX(load_id) INTO v_load_id FROM audit.load_log;

    DELETE FROM audit.test_results WHERE load_id = v_load_id;

    -- Staging row counts must match with the src row counts
    SELECT ABS((SELECT count(*) FROM src.assessments) - (SELECT count(*) FROM stg.stg_assessments))
         + ABS((SELECT count(*) FROM src.payments)    - (SELECT count(*) FROM stg.stg_payments))
    INTO v_cnt;
    INSERT INTO audit.test_results (load_id, test_category, test_name, status, expected_value, actual_value, details)
    VALUES (v_load_id, 'COMPLETENESS', 'src_equals_stg_row_counts',
            CASE WHEN v_cnt = 0 THEN 'PASS' ELSE 'FAIL' END,
            '0 diff', v_cnt::text || ' diff',
            'Verifies stg.stg_assessments and stg.stg_payments match src counts 1:1');

    -- No NULL required keys in the mart.fct_term_bill
    SELECT count(*) INTO v_cnt
    FROM mart.fct_term_bill
    WHERE assessment_id IS NULL OR student_key IS NULL OR term_key IS NULL
       OR assessed_date_key IS NULL OR due_date_key IS NULL;
    INSERT INTO audit.test_results (load_id, test_category, test_name, status, expected_value, actual_value, details)
    VALUES (v_load_id, 'COMPLETENESS', 'fct_term_bill_no_null_required_keys',
            CASE WHEN v_cnt = 0 THEN 'PASS' ELSE 'FAIL' END,
            '0', v_cnt::text,
            'Required keys (student_key, term_key, assessed_date_key, due_date_key) must never be NULL');

    -- Checking for validity using the formula: amount_due = tuition + misc_fees - discount and balance = amount_due - amount_paid
    SELECT count(*) INTO v_cnt
    FROM mart.fct_term_bill
    WHERE amount_due <> (tuition + misc_fees - discount)
       OR balance <> (amount_due - amount_paid)
       OR amount_due < 0 OR amount_paid < 0;
    INSERT INTO audit.test_results (load_id, test_category, test_name, status, expected_value, actual_value, details)
    VALUES (v_load_id, 'VALIDITY', 'fct_term_bill_arithmetic_and_nonnegative',
            CASE WHEN v_cnt = 0 THEN 'PASS' ELSE 'FAIL' END,
            '0', v_cnt::text,
            'Checks amount_due = tuition + misc_fees - discount and balance = amount_due - amount_paid');

    -- Checking for validity: All loaded payments must have amount > 0
    SELECT count(*) INTO v_cnt FROM mart.fct_payment WHERE amount <= 0 OR amount IS NULL;
    INSERT INTO audit.test_results (load_id, test_category, test_name, status, expected_value, actual_value, details)
    VALUES (v_load_id, 'VALIDITY', 'fct_payment_positive_amount',
            CASE WHEN v_cnt = 0 THEN 'PASS' ELSE 'FAIL' END,
            '0', v_cnt::text,
            'Every payment in mart.fct_payment must be strictly positive (> 0)');

    -- Checking for validity: Grain of fct_term_bill must be one row per student per term bill
    SELECT count(*) INTO v_cnt FROM (
        SELECT student_key, term_key FROM mart.fct_term_bill GROUP BY student_key, term_key HAVING count(*) > 1
    ) d;
    INSERT INTO audit.test_results (load_id, test_category, test_name, status, expected_value, actual_value, details)
    VALUES (v_load_id, 'UNIQUENESS', 'fct_term_bill_grain_unique',
            CASE WHEN v_cnt = 0 THEN 'PASS' ELSE 'FAIL' END,
            '0 duplicates', v_cnt::text || ' duplicates',
            'Enforces grain: one row per (student_key, term_key)');

    -- Checking for uniqueness: One row per official receipt in the fct_payment
    SELECT count(*) INTO v_cnt FROM (
        SELECT payment_id FROM mart.fct_payment GROUP BY payment_id HAVING count(*) > 1
    ) d;
    INSERT INTO audit.test_results (load_id, test_category, test_name, status, expected_value, actual_value, details)
    VALUES (v_load_id, 'UNIQUENESS', 'fct_payment_receipt_unique',
            CASE WHEN v_cnt = 0 THEN 'PASS' ELSE 'FAIL' END,
            '0 duplicates', v_cnt::text || ' duplicates',
            'Every official receipt (payment_id) appears at most once in mart.fct_payment');

    -- Checking for referential: Every fact key exists in its own dimension
    SELECT count(*) INTO v_cnt
    FROM mart.fct_term_bill f
    LEFT JOIN shared.dim_student s  ON s.student_key = f.student_key
    LEFT JOIN shared.dim_term    t  ON t.term_key    = f.term_key
    LEFT JOIN shared.dim_date    da ON da.date_key   = f.assessed_date_key
    LEFT JOIN shared.dim_date    dd ON dd.date_key   = f.due_date_key
    LEFT JOIN shared.dim_date    df ON df.date_key   = f.first_payment_date_key
    LEFT JOIN shared.dim_date    dl ON dl.date_key   = f.last_payment_date_key
    LEFT JOIN shared.dim_date    dp ON dp.date_key   = f.fully_paid_date_key
    WHERE s.student_key IS NULL
       OR t.term_key IS NULL
       OR da.date_key IS NULL
       OR dd.date_key IS NULL
       OR (f.first_payment_date_key IS NOT NULL AND df.date_key IS NULL)
       OR (f.last_payment_date_key  IS NOT NULL AND dl.date_key IS NULL)
       OR (f.fully_paid_date_key    IS NOT NULL AND dp.date_key IS NULL);
    INSERT INTO audit.test_results (load_id, test_category, test_name, status, expected_value, actual_value, details)
    VALUES (v_load_id, 'REFERENTIAL', 'fct_term_bill_all_fk_exist',
            CASE WHEN v_cnt = 0 THEN 'PASS' ELSE 'FAIL' END,
            '0 orphans', v_cnt::text || ' orphans',
            'Verifies every required and populated milestone key exists in shared dimensions');

    -- Checking for reconciliation: Source payments = loaded + rejected + duplicates removed
    SELECT
        (src_payments_rows - (payments_loaded + payments_rejected + payments_dups_removed))::integer,
        (src_payments_numeric_pesos - (loaded_payments_pesos + rejected_payments_pesos + dup_payments_pesos))
    INTO v_cnt, v_diff
    FROM audit.load_log WHERE load_id = v_load_id;
    INSERT INTO audit.test_results (load_id, test_category, test_name, status, expected_value, actual_value, details)
    VALUES (v_load_id, 'RECONCILIATION', 'payments_row_and_peso_reconciliation',
            CASE WHEN v_cnt = 0 AND v_diff = 0.00 THEN 'PASS' ELSE 'FAIL' END,
            '0 rows / 0.00 PHP diff', FORMAT('%s rows / %s PHP diff', v_cnt, v_diff),
            'Source payments = loaded + rejected + duplicates removed (in rows and numeric pesos)');

    -- Checking for freshness: Every channel must send data within 14 days of load_date
    SELECT STRING_AGG(FORMAT('%s (%s days stale)', channel_code, days_since_last), ', ')
    INTO v_stale
    FROM audit.freshness_alerts
    WHERE load_id = v_load_id AND is_stale;
    INSERT INTO audit.test_results (load_id, test_category, test_name, status, expected_value, actual_value, details)
    VALUES (v_load_id, 'FRESHNESS', 'payment_channel_14_day_freshness',
            CASE WHEN v_stale IS NULL THEN 'PASS' ELSE 'ALERT' END,
            'All channels <= 14 days',
            COALESCE(v_stale, 'All fresh'),
            'Channels with newest payment > 14 days older than load_date trigger a freshness alert');
END;
$$;

-- 2. Evidence Queries
\echo '3.1 Staging Check: src vs stg Row Counts'
SELECT 'assessments' AS entity,
       (SELECT count(*) FROM src.assessments) AS src_rows,
       (SELECT count(*) FROM stg.stg_assessments) AS stg_rows
UNION ALL
SELECT 'payments',
       (SELECT count(*) FROM src.payments),
       (SELECT count(*) FROM stg.stg_payments);

\echo '3.2 Cleaning Rules Summary (Latest Load)'
SELECT table_name, rule_name, action_taken, rows_affected, problem_description
FROM audit.cleaning_rule_metrics
WHERE load_id = (SELECT MAX(load_id) FROM audit.load_log)
ORDER BY table_name, metric_id;

\echo '3.3 Fact Load & Referential Integrity Proof'
SELECT
    count(*) AS fct_term_bill_rows,
    count(*) FILTER (WHERE f.student_key IS NULL OR f.term_key IS NULL OR f.assessed_date_key IS NULL OR f.due_date_key IS NULL) AS missing_required_keys,
    count(*) FILTER (WHERE s.student_key IS NULL OR t.term_key IS NULL OR da.date_key IS NULL OR dd.date_key IS NULL) AS unmatched_dim_keys
FROM mart.fct_term_bill f
LEFT JOIN shared.dim_student s  ON s.student_key = f.student_key
LEFT JOIN shared.dim_term    t  ON t.term_key    = f.term_key
LEFT JOIN shared.dim_date    da ON da.date_key   = f.assessed_date_key
LEFT JOIN shared.dim_date    dd ON dd.date_key   = f.due_date_key;

\echo '3.4 & 3.10 Audit Totals Reconciliation'
SELECT
    load_id,
    load_type,
    load_date,
    src_assessments_rows,
    assessments_loaded,
    assessments_rejected,
    assessments_dups_removed,
    (assessments_loaded + assessments_rejected + assessments_dups_removed) AS assessments_accounted,
    src_payments_rows,
    payments_loaded,
    payments_rejected,
    payments_dups_removed,
    (payments_loaded + payments_rejected + payments_dups_removed) AS payments_accounted,
    src_payments_numeric_pesos,
    loaded_payments_pesos,
    rejected_payments_pesos,
    dup_payments_pesos,
    (loaded_payments_pesos + rejected_payments_pesos + dup_payments_pesos) AS pesos_accounted
FROM audit.load_log
ORDER BY load_id;

\echo '3.5 Test Results Table'
SELECT test_category, test_name, status, expected_value, actual_value, details
FROM audit.test_results
WHERE load_id = (SELECT MAX(load_id) FROM audit.load_log)
ORDER BY test_id;

\echo '3.6 Rejects Grouped by Reason + 3 Sample Rows'
SELECT reject_reason, count(*) AS rejected_rows, COALESCE(SUM(parsed_amount), 0.00) AS numeric_pesos
FROM rej.rej_payments
GROUP BY reject_reason
ORDER BY rejected_rows DESC;

SELECT reject_id, reject_reason, raw_payment_id, raw_student_id, raw_academic_term, raw_amount, raw_channel, raw_updated_at
FROM rej.rej_payments
ORDER BY reject_id
LIMIT 3;

\echo '3.8 Ready for Schema Change (information_schema.columns comparison)'
SELECT
    COALESCE(e.table_name, s.table_name)       AS table_name,
    COALESCE(e.ordinal_position, s.ordinal_position) AS pos,
    e.column_name                              AS expected_column,
    s.column_name                              AS actual_src_column,
    s.data_type                                AS actual_type,
    CASE
        WHEN e.column_name IS NULL THEN 'NEW_COLUMN_IN_SRC'
        WHEN s.column_name IS NULL THEN 'MISSING_FROM_SRC'
        WHEN e.data_type <> s.data_type THEN 'TYPE_CHANGED'
        ELSE 'OK'
    END AS schema_status
FROM audit.expected_source_columns e
FULL OUTER JOIN information_schema.columns s
  ON s.table_schema = 'src'
 AND s.table_name   = e.table_name
 AND s.column_name  = e.column_name
WHERE COALESCE(s.table_schema, 'src') = 'src'
  AND COALESCE(s.table_name, e.table_name) IN ('assessments', 'payments')
ORDER BY table_name, pos, expected_column, actual_src_column;

\echo '3.10 Freshness Alert Firing'
SELECT load_id, load_date, channel_code, newest_payment_at, days_since_last, threshold_days, is_stale
FROM audit.freshness_alerts
WHERE load_id = (SELECT MAX(load_id) FROM audit.load_log)
ORDER BY days_since_last DESC;