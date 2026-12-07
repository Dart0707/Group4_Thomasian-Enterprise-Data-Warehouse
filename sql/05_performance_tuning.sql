-- creates physical indexes + summary materialized view and benchmarks
-- Q1 before & after

\set ON_ERROR_STOP on

-- 6.1: EXPLAIN (ANALYZE, BUFFERS) before tuning (Q1 ROLLUP on base star schema)
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    c.college_code,
    p.program_code,
    t.term_code,
    COUNT(*)         AS bills,
    SUM(f.amount_due)  AS assessed_pesos,
    SUM(f.amount_paid) AS paid_pesos,
    SUM(f.balance)     AS unpaid_pesos
FROM mart.fct_term_bill f
JOIN shared.dim_student s ON s.student_key = f.student_key
JOIN shared.dim_program p ON p.program_key = s.program_key
JOIN shared.dim_college c ON c.college_key = p.college_key
JOIN shared.dim_term    t ON t.term_key    = f.term_key
GROUP BY ROLLUP (c.college_code, p.program_code, t.term_code);

-- applying physical tuning: indexes + pre-aggregated summary table
BEGIN;

CREATE INDEX IF NOT EXISTS idx_fct_term_bill_student_key
    ON mart.fct_term_bill (student_key);
CREATE INDEX IF NOT EXISTS idx_fct_term_bill_term_status
    ON mart.fct_term_bill (term_key, payment_status)
    INCLUDE (amount_due, amount_paid, balance);
CREATE INDEX IF NOT EXISTS idx_fct_payment_assessment_id
    ON mart.fct_payment (assessment_id);
CREATE INDEX IF NOT EXISTS idx_fct_payment_term_date_channel
    ON mart.fct_payment (term_key, paid_date_key, channel_key)
    INCLUDE (amount);

DROP MATERIALIZED VIEW IF EXISTS mart.mv_college_program_term_summary;
CREATE MATERIALIZED VIEW mart.mv_college_program_term_summary AS
SELECT
    f.college_code,
    f.college_name,
    f.program_code,
    f.program_name,
    f.term_code,
    f.term_name,
    COUNT(*)                              AS bills,
    SUM(f.assessed_amount)                AS assessed_pesos,
    SUM(f.collected_amount)               AS paid_pesos,
    SUM(f.unpaid_balance)                 AS unpaid_pesos,
    COUNT(*) FILTER (WHERE f.is_fully_paid) AS fully_paid_bills
FROM mart.v_governed_collections f
GROUP BY
    f.college_code, f.college_name,
    f.program_code, f.program_name,
    f.term_code, f.term_name;

CREATE UNIQUE INDEX idx_mv_college_program_term
    ON mart.mv_college_program_term_summary (college_code, program_code, term_code);

COMMIT;

ANALYZE mart.fct_term_bill;
ANALYZE mart.fct_payment;
ANALYZE mart.mv_college_program_term_summary;
ANALYZE shared.dim_student;
ANALYZE shared.dim_program;
ANALYZE shared.dim_college;
ANALYZE shared.dim_term;

-- 6.2: EXPLAIN (ANALYZE, BUFFERS) after tuning (Q1 ROLLUP via summary table)
EXPLAIN (ANALYZE, BUFFERS)
SELECT
    college_code,
    program_code,
    term_code,
    SUM(bills)          AS bills,
    SUM(assessed_pesos) AS assessed_pesos,
    SUM(paid_pesos)     AS paid_pesos,
    SUM(unpaid_pesos)   AS unpaid_pesos
FROM mart.mv_college_program_term_summary
GROUP BY ROLLUP (college_code, program_code, term_code);
