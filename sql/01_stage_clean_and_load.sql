\set ON_ERROR_STOP on
SET client_min_messages = warning;

\if :{?load_date}
\else
\set load_date '2026-06-07'
\endif

BEGIN;

-- Store load_date in session config so the DO block can read it cleanly
SELECT set_config('tedw.load_date', :'load_date', true);

DO $$
DECLARE
    v_load_date              date := current_setting('tedw.load_date')::date;
    v_load_id                integer;
    v_watermark_before       timestamp;
    v_watermark_after        timestamp;
    v_load_type              text;

    v_src_assess_rows        integer;
    v_stg_assess_rows        integer;
    v_assess_dups            integer;
    v_assess_rej             integer;
    v_assess_loaded          integer;

    v_src_pay_rows           integer;
    v_stg_pay_rows           integer;
    v_pay_dups               integer;
    v_dup_pesos              numeric(14,2);
    v_delta_picked_up        integer;
    v_pay_inserted           integer := 0;
    v_pay_updated            integer := 0;
    v_pay_rej_total          integer;
    v_pay_loaded_total       integer;

    v_src_pay_pesos          numeric(14,2);
    v_loaded_pay_pesos       numeric(14,2);
    v_rej_pay_pesos          numeric(14,2);
BEGIN
    SELECT watermark_ts INTO v_watermark_before
    FROM audit.watermarks
    WHERE table_name = 'src.payments';

--Stage 1-to-1 raw text copies from src -> stg
    TRUNCATE stg.stg_assessments, stg.stg_payments;

    INSERT INTO stg.stg_assessments (
        assessment_id, student_id, academic_term, assessed_on, units,
        tuition, misc_fees, discount, total_due, due_date, updated_at
    )
    SELECT
        assessment_id, student_id, academic_term, assessed_on, units,
        tuition, misc_fees, discount, total_due, due_date, updated_at
    FROM src.assessments;

    INSERT INTO stg.stg_payments (
        payment_id, student_id, academic_term, paid_at, amount, channel, updated_at
    )
    SELECT
        payment_id, student_id, academic_term, paid_at, amount, channel, updated_at
    FROM src.payments;

    SELECT count(*) INTO v_src_assess_rows FROM src.assessments;
    SELECT count(*) INTO v_stg_assess_rows FROM stg.stg_assessments;
    SELECT count(*) INTO v_src_pay_rows    FROM src.payments;
    SELECT count(*) INTO v_stg_pay_rows    FROM stg.stg_payments;

    -- Determine load type from watermark & pending source changes
    IF v_watermark_before <= TIMESTAMP '1900-01-01 00:00:00' THEN
        v_load_type := 'FULL';
    ELSIF EXISTS (
        SELECT 1 FROM stg.stg_payments
        WHERE int.parse_flex_timestamp(updated_at) > v_watermark_before
    ) THEN
        v_load_type := 'INCREMENTAL';
    ELSE
        v_load_type := 'RERUN';
    END IF;

    INSERT INTO audit.load_log (
        load_type, load_date, watermark_before,
        src_assessments_rows, stg_assessments_rows,
        src_payments_rows, stg_payments_rows
    )
    VALUES (
        v_load_type, v_load_date, v_watermark_before,
        v_src_assess_rows, v_stg_assess_rows,
        v_src_pay_rows, v_stg_pay_rows
    )
    RETURNING load_id INTO v_load_id;

--Assessments: Deduplicate, clean, validate, and upsert into int
    CREATE TEMP TABLE tmp_assess_dedup ON COMMIT DROP AS
    SELECT *,
           ROW_NUMBER() OVER (
               PARTITION BY assessment_id, student_id, academic_term, assessed_on,
                            units, tuition, misc_fees, discount, total_due, due_date, updated_at
               ORDER BY assessment_id
           ) AS exact_rn
    FROM stg.stg_assessments;

    SELECT count(*) INTO v_assess_dups FROM tmp_assess_dedup WHERE exact_rn > 1;

    CREATE TEMP TABLE tmp_assess_parsed ON COMMIT DROP AS
    SELECT
        BTRIM(d.assessment_id)                         AS assessment_id,
        d.student_id                                   AS raw_student_id,
        int.clean_student_id(d.student_id)             AS clean_student_id,
        d.academic_term                                AS raw_academic_term,
        int.clean_term_code(d.academic_term)           AS clean_term_code,
        d.assessed_on                                  AS raw_assessed_on,
        int.parse_flex_date(d.assessed_on)             AS clean_assessed_on,
        d.due_date                                     AS raw_due_date,
        int.parse_flex_date(d.due_date)                AS clean_due_date,
        d.units                                        AS raw_units,
        CASE WHEN BTRIM(d.units) ~ '^[0-9]+$' THEN BTRIM(d.units)::smallint ELSE NULL END AS clean_units,
        d.tuition                                      AS raw_tuition,
        int.clean_money(d.tuition)                     AS clean_tuition,
        d.misc_fees                                    AS raw_misc_fees,
        int.clean_money(d.misc_fees)                   AS clean_misc_fees,
        d.discount                                     AS raw_discount,
        int.clean_money(d.discount)                    AS clean_discount,
        d.total_due                                    AS raw_total_due,
        int.clean_money(d.total_due)                   AS clean_raw_total_due,
        d.updated_at                                   AS raw_updated_at,
        int.parse_flex_timestamp(d.updated_at)         AS clean_updated_at
    FROM tmp_assess_dedup d
    WHERE d.exact_rn = 1;

    CREATE TEMP TABLE tmp_assess_resolved ON COMMIT DROP AS
    SELECT
        p.*,
        (p.clean_tuition + p.clean_misc_fees - p.clean_discount) AS computed_total_due,
        t.term_key,
        s.student_key,
        CASE
            WHEN p.assessment_id IS NULL OR p.assessment_id = '' THEN 'Missing assessment_id'
            WHEN p.clean_student_id IS NULL THEN 'Invalid student_id format'
            WHEN p.clean_term_code IS NULL OR t.term_key IS NULL THEN 'Invalid or unknown academic_term'
            WHEN p.clean_assessed_on IS NULL THEN 'Unparseable assessed_on date'
            WHEN p.clean_due_date IS NULL THEN 'Unparseable due_date'
            WHEN p.clean_units IS NULL OR p.clean_units <= 0 THEN 'Invalid units'
            WHEN p.clean_tuition IS NULL OR p.clean_misc_fees IS NULL OR p.clean_discount IS NULL THEN 'Unparseable monetary component'
            WHEN p.clean_tuition < 0 OR p.clean_misc_fees < 0 OR p.clean_discount < 0 THEN 'Negative monetary component'
            WHEN s.student_key IS NULL THEN 'Student not found in shared.dim_student for assessed_on date'
            WHEN da.date_key IS NULL THEN 'assessed_on not found in shared.dim_date'
            WHEN dd.date_key IS NULL THEN 'due_date not found in shared.dim_date'
            ELSE NULL
        END AS reject_reason
    FROM tmp_assess_parsed p
    LEFT JOIN shared.dim_term t
      ON t.term_code = p.clean_term_code
    LEFT JOIN shared.dim_student s
      ON s.student_id = p.clean_student_id
     AND p.clean_assessed_on >= s.valid_from
     AND p.clean_assessed_on <  s.valid_to
    LEFT JOIN shared.dim_date da ON da.full_date = p.clean_assessed_on
    LEFT JOIN shared.dim_date dd ON dd.full_date = p.clean_due_date;

    -- Refresh assessment rejects cleanly on full/rerun
    TRUNCATE rej.rej_assessments;
    INSERT INTO rej.rej_assessments (
        load_id, reject_reason,
        raw_assessment_id, raw_student_id, raw_academic_term, raw_assessed_on,
        raw_units, raw_tuition, raw_misc_fees, raw_discount, raw_total_due,
        raw_due_date, raw_updated_at
    )
    SELECT
        v_load_id, reject_reason,
        assessment_id, raw_student_id, raw_academic_term, raw_assessed_on,
        raw_units, raw_tuition, raw_misc_fees, raw_discount, raw_total_due,
        raw_due_date, raw_updated_at
    FROM tmp_assess_resolved
    WHERE reject_reason IS NOT NULL;

    SELECT count(*) INTO v_assess_rej FROM rej.rej_assessments;

    INSERT INTO int.int_assessments_clean (
        assessment_id, student_id, term_code, student_key, term_key,
        assessed_on, due_date, units, tuition, misc_fees, discount,
        raw_total_due, amount_due, was_total_recomputed, updated_at
    )
    SELECT
        assessment_id, clean_student_id, clean_term_code, student_key, term_key,
        clean_assessed_on, clean_due_date, clean_units, clean_tuition, clean_misc_fees, clean_discount,
        COALESCE(clean_raw_total_due, computed_total_due),
        computed_total_due,
        (clean_raw_total_due IS DISTINCT FROM computed_total_due),
        clean_updated_at
    FROM tmp_assess_resolved
    WHERE reject_reason IS NULL
    ON CONFLICT (assessment_id) DO UPDATE SET
        student_id           = EXCLUDED.student_id,
        term_code            = EXCLUDED.term_code,
        student_key          = EXCLUDED.student_key,
        term_key             = EXCLUDED.term_key,
        assessed_on          = EXCLUDED.assessed_on,
        due_date             = EXCLUDED.due_date,
        units                = EXCLUDED.units,
        tuition              = EXCLUDED.tuition,
        misc_fees            = EXCLUDED.misc_fees,
        discount             = EXCLUDED.discount,
        raw_total_due        = EXCLUDED.raw_total_due,
        amount_due           = EXCLUDED.amount_due,
        was_total_recomputed = EXCLUDED.was_total_recomputed,
        updated_at           = EXCLUDED.updated_at;

    SELECT count(*) INTO v_assess_loaded FROM int.int_assessments_clean;

    -- Log assessment cleaning rule counts (recorded once per FULL load, or if metrics empty)
    INSERT INTO audit.cleaning_rule_metrics (load_id, table_name, rule_name, problem_description, action_taken, rows_affected)
    VALUES
    (v_load_id, 'assessments', 'dedup_exact_assessments',
     'Exact duplicate assessment rows sent by source extract', 'DEDUP', v_assess_dups),
    (v_load_id, 'assessments', 'trim_upper_student_id',
     'Leading/trailing spaces or lowercase student_id', 'FIX',
     (SELECT count(*) FROM tmp_assess_resolved WHERE raw_student_id IS DISTINCT FROM clean_student_id)),
    (v_load_id, 'assessments', 'normalize_academic_term',
     'Non-standard term labels (e.g. 1st Semester 2025-2026, AY2025-26 S1)', 'FIX',
     (SELECT count(*) FROM tmp_assess_resolved WHERE BTRIM(raw_academic_term) IS DISTINCT FROM clean_term_code)),
    (v_load_id, 'assessments', 'parse_multiformat_assessed_on',
     'Non-ISO date strings (DD-Mon-YYYY, MM/DD/YYYY)', 'FIX',
     (SELECT count(*) FROM tmp_assess_resolved WHERE BTRIM(raw_assessed_on) !~ '^\d{4}-\d{2}-\d{2}$')),
    (v_load_id, 'assessments', 'strip_currency_and_commas',
     'Currency prefix (P/PHP) or thousands commas in tuition, misc_fees, discount, total_due', 'FIX',
     (SELECT count(*) FROM tmp_assess_resolved
      WHERE raw_tuition ~ '(P|,)' OR raw_misc_fees ~ '(P|,)' OR raw_discount ~ '(P|,)' OR raw_total_due ~ '(P|,)')),
    (v_load_id, 'assessments', 'recompute_mismatched_total_due',
     'total_due != tuition + misc_fees - discount (components are right, total_due is wrong)', 'FIX',
     (SELECT count(*) FROM tmp_assess_resolved WHERE reject_reason IS NULL AND clean_raw_total_due IS DISTINCT FROM computed_total_due));

--Payments: Deduplicate, apply CDC watermark, clean, reject, and upsert
    CREATE TEMP TABLE tmp_pay_dedup ON COMMIT DROP AS
    SELECT *,
           ROW_NUMBER() OVER (
               PARTITION BY payment_id, student_id, academic_term, paid_at, amount, channel, updated_at
               ORDER BY payment_id
           ) AS exact_rn
    FROM stg.stg_payments;

    SELECT count(*), COALESCE(SUM(int.clean_money(amount)), 0.00)
    INTO v_pay_dups, v_dup_pesos
    FROM tmp_pay_dedup
    WHERE exact_rn > 1;

    -- CDC watermark filter on deduplicated rows
    CREATE TEMP TABLE tmp_pay_delta ON COMMIT DROP AS
    SELECT
        BTRIM(d.payment_id)                   AS payment_id,
        d.student_id                          AS raw_student_id,
        int.clean_student_id(d.student_id)    AS clean_student_id,
        d.academic_term                       AS raw_academic_term,
        int.clean_term_code(d.academic_term)  AS clean_term_code,
        d.paid_at                             AS raw_paid_at,
        int.parse_flex_timestamp(d.paid_at)   AS clean_paid_at,
        d.amount                              AS raw_amount,
        int.clean_money(d.amount)             AS clean_amount,
        UPPER(BTRIM(d.channel))               AS clean_channel,
        d.channel                             AS raw_channel,
        d.updated_at                          AS raw_updated_at,
        int.parse_flex_timestamp(d.updated_at) AS clean_updated_at
    FROM tmp_pay_dedup d
    WHERE d.exact_rn = 1
      AND int.parse_flex_timestamp(d.updated_at) > v_watermark_before;

    SELECT count(*) INTO v_delta_picked_up FROM tmp_pay_delta;

    CREATE TEMP TABLE tmp_pay_resolved ON COMMIT DROP AS
    SELECT
        p.*,
        p.clean_paid_at::date AS clean_paid_date,
        a.assessment_id,
        t.term_key,
        s.student_key,
        ch.channel_key,
        CASE
            WHEN p.payment_id IS NULL OR p.payment_id = '' THEN 'Missing payment_id'
            WHEN p.clean_amount IS NULL THEN 'Invalid or missing amount (non-numeric or NULL)'
            WHEN p.clean_amount <= 0 THEN 'Non-positive payment amount (<= 0)'
            WHEN p.clean_student_id IS NULL THEN 'Invalid student_id format'
            WHEN p.clean_term_code IS NULL OR t.term_key IS NULL THEN 'Invalid or unknown academic_term'
            WHEN a.assessment_id IS NULL THEN 'Orphan payment (no matching term bill for student and term)'
            WHEN p.clean_paid_at IS NULL OR dd.date_key IS NULL THEN 'Unparseable or out-of-range paid_at date'
            WHEN ch.channel_key IS NULL THEN 'Unknown payment channel'
            WHEN s.student_key IS NULL THEN 'Student not found in shared.dim_student for paid_at date'
            ELSE NULL
        END AS reject_reason
    FROM tmp_pay_delta p
    LEFT JOIN shared.dim_term t
      ON t.term_code = p.clean_term_code
    LEFT JOIN int.int_assessments_clean a
      ON a.student_id = p.clean_student_id
     AND a.term_code  = p.clean_term_code
    LEFT JOIN shared.dim_student s
      ON s.student_id = p.clean_student_id
     AND p.clean_paid_at::date >= s.valid_from
     AND p.clean_paid_at::date <  s.valid_to
    LEFT JOIN shared.dim_date dd
      ON dd.full_date = p.clean_paid_at::date
    LEFT JOIN mart.dim_channel ch
      ON ch.channel_code = p.clean_channel;

-- Log rejected delta rows (idempotent via unique constraint on (raw_payment_id, reject_reason))
    INSERT INTO rej.rej_payments (
        load_id, reject_reason,
        raw_payment_id, raw_student_id, raw_academic_term,
        raw_paid_at, raw_amount, raw_channel, raw_updated_at, parsed_amount
    )
    SELECT
        v_load_id, reject_reason,
        payment_id, raw_student_id, raw_academic_term,
        raw_paid_at, raw_amount, raw_channel, raw_updated_at, clean_amount
    FROM tmp_pay_resolved
    WHERE reject_reason IS NOT NULL
    ON CONFLICT (raw_payment_id, reject_reason) DO NOTHING;

    -- Upsert valid delta rows into int.int_payments_clean
    INSERT INTO int.int_payments_clean (
        payment_id, assessment_id, student_id, term_code, student_key, term_key,
        paid_at, paid_date, amount, channel_code, updated_at
    )
    SELECT
        payment_id, assessment_id, clean_student_id, clean_term_code, student_key, term_key,
        clean_paid_at, clean_paid_date, clean_amount, clean_channel, clean_updated_at
    FROM tmp_pay_resolved
    WHERE reject_reason IS NULL
    ON CONFLICT (payment_id) DO UPDATE SET
        assessment_id = EXCLUDED.assessment_id,
        student_id    = EXCLUDED.student_id,
        term_code     = EXCLUDED.term_code,
        student_key   = EXCLUDED.student_key,
        term_key      = EXCLUDED.term_key,
        paid_at       = EXCLUDED.paid_at,
        paid_date     = EXCLUDED.paid_date,
        amount        = EXCLUDED.amount,
        channel_code  = EXCLUDED.channel_code,
        updated_at    = EXCLUDED.updated_at;

-- Log payment cleaning rule metrics for this batch
    INSERT INTO audit.cleaning_rule_metrics (load_id, table_name, rule_name, problem_description, action_taken, rows_affected)
    VALUES
    (v_load_id, 'payments', 'dedup_exact_payments',
     'Exact duplicate payment receipts in source extract', 'DEDUP', v_pay_dups),
    (v_load_id, 'payments', 'trim_upper_student_id',
     'Leading/trailing spaces or lowercase student_id (delta batch)', 'FIX',
     (SELECT count(*) FROM tmp_pay_resolved WHERE raw_student_id IS DISTINCT FROM clean_student_id)),
    (v_load_id, 'payments', 'normalize_academic_term',
     'Non-standard term labels (delta batch)', 'FIX',
     (SELECT count(*) FROM tmp_pay_resolved WHERE BTRIM(raw_academic_term) IS DISTINCT FROM clean_term_code)),
    (v_load_id, 'payments', 'parse_multiformat_paid_at',
     'Non-ISO paid_at timestamps (MM/DD/YYYY HH:MI, DD-Mon-YYYY HH:MI) (delta batch)', 'FIX',
     (SELECT count(*) FROM tmp_pay_resolved WHERE BTRIM(raw_paid_at) !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$')),
    (v_load_id, 'payments', 'strip_currency_and_commas_amount',
     'Currency prefix (P/PHP) or commas in payment amount (delta batch)', 'FIX',
     (SELECT count(*) FROM tmp_pay_resolved WHERE raw_amount ~ '(P|,)')),
    (v_load_id, 'payments', 'reject_invalid_or_nonpositive_amount',
     'NULL, non-numeric, zero, or negative payment amount (delta batch)', 'REJECT',
     (SELECT count(*) FROM tmp_pay_resolved WHERE reject_reason LIKE '%amount%')),
    (v_load_id, 'payments', 'reject_orphan_payments',
     'Payment has no matching student term bill in assessments (delta batch)', 'REJECT',
     (SELECT count(*) FROM tmp_pay_resolved WHERE reject_reason LIKE 'Orphan payment%'));

--Upsert mart.fct_payment (counting exact inserts vs updates)
    WITH upserted AS (
        INSERT INTO mart.fct_payment (
            payment_id, assessment_id, student_key, term_key, paid_date_key,
            channel_key, paid_at, amount, updated_at, created_load_id, updated_load_id
        )
        SELECT
            r.payment_id,
            r.assessment_id,
            r.student_key,
            r.term_key,
            TO_CHAR(r.clean_paid_date, 'YYYYMMDD')::integer AS paid_date_key,
            r.channel_key,
            r.clean_paid_at,
            r.clean_amount,
            r.clean_updated_at,
            v_load_id,
            v_load_id
        FROM tmp_pay_resolved r
        WHERE r.reject_reason IS NULL
        ON CONFLICT (payment_id) DO UPDATE SET
            assessment_id   = EXCLUDED.assessment_id,
            student_key     = EXCLUDED.student_key,
            term_key        = EXCLUDED.term_key,
            paid_date_key   = EXCLUDED.paid_date_key,
            channel_key     = EXCLUDED.channel_key,
            paid_at         = EXCLUDED.paid_at,
            amount          = EXCLUDED.amount,
            updated_at      = EXCLUDED.updated_at,
            updated_load_id = v_load_id
        WHERE mart.fct_payment.amount IS DISTINCT FROM EXCLUDED.amount
           OR mart.fct_payment.paid_at IS DISTINCT FROM EXCLUDED.paid_at
           OR mart.fct_payment.updated_at IS DISTINCT FROM EXCLUDED.updated_at
        RETURNING (xmax = 0) AS is_insert
    )
    SELECT
        COALESCE(SUM(CASE WHEN is_insert THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN NOT is_insert THEN 1 ELSE 0 END), 0)
    INTO v_pay_inserted, v_pay_updated
    FROM upserted;

--Build / Refresh mart.fct_term_bill accumulating snapshot
    WITH payment_running AS (
        SELECT
            fp.assessment_id,
            fp.paid_date_key,
            fp.paid_at,
            fp.amount,
            fp.updated_at,
            SUM(fp.amount) OVER (
                PARTITION BY fp.assessment_id
                ORDER BY fp.paid_at, fp.payment_id
            ) AS running_paid
        FROM mart.fct_payment fp
    ),
    bill_agg AS (
        SELECT
            a.assessment_id,
            a.student_key,
            a.term_key,
            TO_CHAR(a.assessed_on, 'YYYYMMDD')::integer AS assessed_date_key,
            TO_CHAR(a.due_date,    'YYYYMMDD')::integer AS due_date_key,
            MIN(pr.paid_date_key) AS first_payment_date_key,
            MAX(pr.paid_date_key) AS last_payment_date_key,
            MIN(CASE WHEN pr.running_paid >= a.amount_due THEN pr.paid_date_key END) AS fully_paid_date_key,
            a.units,
            a.tuition,
            a.misc_fees,
            a.discount,
            a.amount_due,
            COALESCE(SUM(pr.amount), 0.00) AS amount_paid,
            a.amount_due - COALESCE(SUM(pr.amount), 0.00) AS balance,
            COUNT(pr.amount)::integer AS payment_count,
            CASE
                WHEN MIN(CASE WHEN pr.running_paid >= a.amount_due THEN pr.paid_at::date END) IS NOT NULL
                THEN (MIN(CASE WHEN pr.running_paid >= a.amount_due THEN pr.paid_at::date END) - a.assessed_on)
                ELSE NULL
            END AS days_to_full_payment,
            CASE
                WHEN COALESCE(SUM(pr.amount), 0.00) = 0 THEN 'Unpaid'
                WHEN COALESCE(SUM(pr.amount), 0.00) >= a.amount_due THEN 'Fully Paid'
                ELSE 'Partly Paid'
            END AS payment_status,
            (COALESCE(SUM(pr.amount), 0.00) >= a.amount_due) AS is_fully_paid,
            GREATEST(a.updated_at, COALESCE(MAX(pr.updated_at), a.updated_at)) AS updated_at
        FROM int.int_assessments_clean a
        LEFT JOIN payment_running pr
          ON pr.assessment_id = a.assessment_id
        GROUP BY
            a.assessment_id, a.student_key, a.term_key,
            a.assessed_on, a.due_date, a.units, a.tuition,
            a.misc_fees, a.discount, a.amount_due, a.updated_at
    )
    INSERT INTO mart.fct_term_bill (
        assessment_id, student_key, term_key,
        assessed_date_key, due_date_key,
        first_payment_date_key, last_payment_date_key, fully_paid_date_key,
        units, tuition, misc_fees, discount,
        amount_due, amount_paid, balance, payment_count,
        days_to_full_payment, payment_status, is_fully_paid, updated_at
    )
    SELECT
        assessment_id, student_key, term_key,
        assessed_date_key, due_date_key,
        first_payment_date_key, last_payment_date_key, fully_paid_date_key,
        units, tuition, misc_fees, discount,
        amount_due, amount_paid, balance, payment_count,
        days_to_full_payment, payment_status, is_fully_paid, updated_at
    FROM bill_agg
    ON CONFLICT (assessment_id) DO UPDATE SET
        student_key            = EXCLUDED.student_key,
        term_key               = EXCLUDED.term_key,
        assessed_date_key      = EXCLUDED.assessed_date_key,
        due_date_key           = EXCLUDED.due_date_key,
        first_payment_date_key = EXCLUDED.first_payment_date_key,
        last_payment_date_key  = EXCLUDED.last_payment_date_key,
        fully_paid_date_key    = EXCLUDED.fully_paid_date_key,
        units                  = EXCLUDED.units,
        tuition                = EXCLUDED.tuition,
        misc_fees              = EXCLUDED.misc_fees,
        discount               = EXCLUDED.discount,
        amount_due             = EXCLUDED.amount_due,
        amount_paid            = EXCLUDED.amount_paid,
        balance                = EXCLUDED.balance,
        payment_count          = EXCLUDED.payment_count,
        days_to_full_payment   = EXCLUDED.days_to_full_payment,
        payment_status         = EXCLUDED.payment_status,
        is_fully_paid          = EXCLUDED.is_fully_paid,
        updated_at             = EXCLUDED.updated_at;

    -- ------------------------------------------------------------------------
    -- 6. Freshness Check per Channel against load_date (threshold: 14 days)
    -- ------------------------------------------------------------------------
    INSERT INTO audit.freshness_alerts (
        load_id, load_date, channel_code, newest_payment_at,
        days_since_last, threshold_days, is_stale
    )
    SELECT
        v_load_id,
        v_load_date,
        ch.channel_code,
        MAX(fp.paid_at) AS newest_payment_at,
        (v_load_date - MAX(fp.paid_at)::date) AS days_since_last,
        14,
        ((v_load_date - MAX(fp.paid_at)::date) > 14) AS is_stale
    FROM mart.dim_channel ch
    LEFT JOIN mart.fct_payment fp ON fp.channel_key = ch.channel_key
    WHERE ch.channel_key > 0
    GROUP BY ch.channel_code;

--Update Watermark & Audit Reconciliation Totals
    SELECT GREATEST(
        v_watermark_before,
        COALESCE((SELECT MAX(updated_at) FROM mart.fct_payment), v_watermark_before),
        COALESCE((SELECT MAX(int.parse_flex_timestamp(raw_updated_at)) FROM rej.rej_payments), v_watermark_before)
    ) INTO v_watermark_after;

    UPDATE audit.watermarks
    SET watermark_ts = v_watermark_after,
        updated_at   = now()
    WHERE table_name = 'src.payments';

    SELECT count(*), COALESCE(SUM(amount), 0.00)
    INTO v_pay_loaded_total, v_loaded_pay_pesos
    FROM mart.fct_payment;

    SELECT count(*), COALESCE(SUM(parsed_amount), 0.00)
    INTO v_pay_rej_total, v_rej_pay_pesos
    FROM rej.rej_payments;

    SELECT COALESCE(SUM(int.clean_money(amount)), 0.00)
    INTO v_src_pay_pesos
    FROM stg.stg_payments;

    UPDATE audit.load_log
    SET finished_at                = now(),
        watermark_after            = v_watermark_after,
        assessments_dups_removed   = v_assess_dups,
        assessments_rejected       = v_assess_rej,
        assessments_loaded         = v_assess_loaded,
        payments_dups_removed      = v_pay_dups,
        payments_rejected          = v_pay_rej_total,
        payments_loaded            = v_pay_loaded_total,
        payments_delta_picked_up   = v_delta_picked_up,
        payments_inserted          = v_pay_inserted,
        payments_updated           = v_pay_updated,
        src_payments_numeric_pesos = v_src_pay_pesos,
        loaded_payments_pesos      = v_loaded_pay_pesos,
        rejected_payments_pesos    = v_rej_pay_pesos,
        dup_payments_pesos         = v_dup_pesos,
        notes = FORMAT(
            'Load %s complete (load_date=%s). Payments: %s = %s loaded + %s rejected + %s exact dups.',
            v_load_type, v_load_date, v_src_pay_rows, v_pay_loaded_total, v_pay_rej_total, v_pay_dups
        )
    WHERE load_id = v_load_id;

    -- Refresh summary materialized view if already created by 05_performance_tuning.sql
    IF to_regclass('mart.mv_college_program_term_summary') IS NOT NULL THEN
        REFRESH MATERIALIZED VIEW mart.mv_college_program_term_summary;
    END IF;
END;
$$;

COMMIT;

\echo 'Latest load log:'
SELECT load_id, load_type, load_date, watermark_before, watermark_after,
       src_assessments_rows, assessments_loaded, assessments_dups_removed, assessments_rejected,
       src_payments_rows, payments_loaded, payments_rejected, payments_dups_removed,
       payments_delta_picked_up, payments_inserted, payments_updated
FROM audit.load_log
ORDER BY load_id DESC
LIMIT 1;