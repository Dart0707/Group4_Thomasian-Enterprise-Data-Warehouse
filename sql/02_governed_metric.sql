-- 02_governed_metric.sql: Single governed metric definition view in schema mart + verification queries.
\
set ON_ERROR_STOP on
SET client_min_messages = warning;
BEGIN;
-- Governed metric view (security_invoker = true so RLS on mart.fct_term_bill is enforced for all roles)
CREATE OR REPLACE VIEW mart.v_governed_collections WITH (security_invoker = true) AS
SELECT f.term_bill_key,
    f.assessment_id,
    t.term_key,
    t.term_code,
    t.academic_year,
    t.term_name,
    c.college_key,
    c.college_code,
    c.college_name,
    p.program_key,
    p.program_code,
    p.program_name,
    s.student_key,
    s.student_id,
    s.full_name AS student_name,
    s.year_level,
    da.full_date AS assessed_date,
    dd.full_date AS due_date,
    df.full_date AS first_payment_date,
    dl.full_date AS last_payment_date,
    dp.full_date AS fully_paid_date,
    f.units,
    f.tuition,
    f.misc_fees,
    f.discount,
    -- Governed core financial metrics (defined once here)
    f.amount_due AS assessed_amount,
    f.amount_paid AS collected_amount,
    (f.amount_due - f.amount_paid)::numeric(12, 2) AS unpaid_balance,
    ROUND(
        100.0 * f.amount_paid / NULLIF(f.amount_due, 0),
        2
    ) AS collection_rate_pct,
    f.payment_count,
    f.days_to_full_payment,
    f.payment_status,
    f.is_fully_paid,
    f.updated_at
FROM mart.fct_term_bill f
    JOIN shared.dim_student s ON s.student_key = f.student_key
    JOIN shared.dim_program p ON p.program_key = s.program_key
    JOIN shared.dim_college c ON c.college_key = p.college_key
    JOIN shared.dim_term t ON t.term_key = f.term_key
    JOIN shared.dim_date da ON da.date_key = f.assessed_date_key
    JOIN shared.dim_date dd ON dd.date_key = f.due_date_key
    LEFT JOIN shared.dim_date df ON df.date_key = f.first_payment_date_key
    LEFT JOIN shared.dim_date dl ON dl.date_key = f.last_payment_date_key
    LEFT JOIN shared.dim_date dp ON dp.date_key = f.fully_paid_date_key;
COMMIT;
-- Verification (Evidence item 5.3): Two different queries reading the governed view that agree on the total
\ echo 'Governed Metric Query A: Totals by College'
SELECT COALESCE(college_code, 'GRAND TOTAL') AS college_code,
    COUNT(*) AS bill_count,
    SUM(assessed_amount) AS total_assessed,
    SUM(collected_amount) AS total_collected,
    SUM(unpaid_balance) AS total_unpaid_balance,
    ROUND(
        100.0 * SUM(collected_amount) / NULLIF(SUM(assessed_amount), 0),
        2
    ) AS collection_rate_pct
FROM mart.v_governed_collections
GROUP BY ROLLUP (college_code)
ORDER BY GROUPING(college_code),
    college_code;
\ echo 'Governed Metric Query B: Totals by Term'
SELECT COALESCE(term_code, 'GRAND TOTAL') AS term_code,
    COUNT(*) AS bill_count,
    SUM(assessed_amount) AS total_assessed,
    SUM(collected_amount) AS total_collected,
    SUM(unpaid_balance) AS total_unpaid_balance,
    ROUND(
        100.0 * SUM(collected_amount) / NULLIF(SUM(assessed_amount), 0),
        2
    ) AS collection_rate_pct
FROM mart.v_governed_collections
GROUP BY ROLLUP (term_code)
ORDER BY GROUPING(term_code),
    term_code;