-- TEDW Group 4 - Student Accounts: Assessment and Payments
-- 03_business_questions.sql: Answers Q1..Q5, ROLLUP subtotal reconciliation, and shared dimension join (7.1).

\set ON_ERROR_STOP on


-- Q1 (ROLLUP): How much is assessed, paid and still unpaid per college,
-- per program and per term, with a subtotal at each level and a grand total?

\echo '=== Q1: Assessed, Paid, and Unpaid by College, Program, and Term (ROLLUP) ==='
    SELECT
        CASE WHEN GROUPING(college_code) = 1 THEN 'GRAND TOTAL' ELSE college_code END AS college,
        CASE
            WHEN GROUPING(college_code) = 1 THEN 'ALL'
            WHEN GROUPING(program_code) = 1 THEN '[College Subtotal]'
            ELSE program_code
        END AS program,
        CASE
            WHEN GROUPING(program_code) = 1 THEN 'ALL'
            WHEN GROUPING(term_code)    = 1 THEN '[Program Subtotal]'
            ELSE term_code
        END AS term,
        COUNT(*)              AS bills,
        SUM(assessed_amount)  AS assessed_pesos,
        SUM(collected_amount) AS paid_pesos,
        SUM(unpaid_balance)   AS unpaid_pesos
    FROM mart.v_governed_collections
    GROUP BY ROLLUP (college_code, program_code, term_code)
    ORDER BY
        GROUPING(college_code), college_code,
        GROUPING(program_code), program_code,
        GROUPING(term_code), term_code;

-- Evidence 5.2: Verify ROLLUP subtotals add up to the grand total
\echo '=== Evidence 5.2: ROLLUP Subtotal Reconciliation Check ==='
WITH r AS (
    SELECT
        GROUPING(college_code) AS g_col,
        GROUPING(program_code) AS g_prog,
        GROUPING(term_code)    AS g_term,
        SUM(assessed_amount)   AS assessed_pesos,
        SUM(collected_amount)  AS paid_pesos,
        SUM(unpaid_balance)    AS unpaid_pesos
    FROM mart.v_governed_collections
    GROUP BY ROLLUP (college_code, program_code, term_code)
)
SELECT
    CASE
        WHEN g_col = 1 AND g_prog = 1 AND g_term = 1 THEN '1. Grand Total'
        WHEN g_col = 0 AND g_prog = 1 AND g_term = 1 THEN '2. Sum of College Subtotals'
        WHEN g_col = 0 AND g_prog = 0 AND g_term = 1 THEN '3. Sum of Program Subtotals'
        WHEN g_col = 0 AND g_prog = 0 AND g_term = 0 THEN '4. Sum of Detail Rows'
    END AS rollup_level,
    SUM(assessed_pesos) AS total_assessed,
    SUM(paid_pesos)     AS total_paid,
    SUM(unpaid_pesos)   AS total_unpaid
FROM r
GROUP BY 1
ORDER BY 1;


-- Q2: How fast are bills paid? Average days from assessment to full payment per college.

\echo '=== Q2: Average Days from Assessment to Full Payment per College ==='
SELECT
    college_code,
    college_name,
    COUNT(*)                                    AS total_bills,
    COUNT(*) FILTER (WHERE is_fully_paid)       AS fully_paid_bills,
    ROUND(AVG(days_to_full_payment), 2)         AS avg_days_to_full_payment,
    MIN(days_to_full_payment)                   AS min_days,
    PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY days_to_full_payment) AS median_days,
    MAX(days_to_full_payment)                   AS max_days
FROM mart.v_governed_collections
GROUP BY college_code, college_name
ORDER BY avg_days_to_full_payment ASC;


-- Q3 (Window Function): What share of bills is fully paid, partly paid and
-- not paid at all in each term?

\echo '=== Q3: Bill Payment Status Share per Term (Window Function) ==='
WITH status_counts AS (
    SELECT
        term_code,
        term_name,
        payment_status,
        COUNT(*) AS bill_count,
        SUM(assessed_amount) AS assessed_pesos,
        SUM(unpaid_balance)  AS unpaid_pesos
    FROM mart.v_governed_collections
    GROUP BY term_code, term_name, payment_status
)
SELECT
    term_code,
    term_name,
    payment_status,
    bill_count,
    SUM(bill_count) OVER (PARTITION BY term_code) AS term_total_bills,
    ROUND(100.0 * bill_count / SUM(bill_count) OVER (PARTITION BY term_code), 2) AS share_pct,
    assessed_pesos,
    unpaid_pesos
FROM status_counts
ORDER BY term_code, payment_status;

-- Q4 (Window Function): What is the running total of payments per day within each term?

\echo '=== Q4: Daily Running Total of Payments per Term (Window Function, Sample + Tail) ==='
WITH daily_pay AS (
    SELECT
        t.term_code,
        d.full_date AS payment_date,
        COUNT(*)    AS receipt_count,
        SUM(fp.amount) AS daily_amount
    FROM mart.fct_payment fp
    JOIN shared.dim_term t ON t.term_key = fp.term_key
    JOIN shared.dim_date d ON d.date_key = fp.paid_date_key
    GROUP BY t.term_code, d.full_date
),
running AS (
    SELECT
        term_code,
        payment_date,
        receipt_count,
        daily_amount,
        SUM(daily_amount) OVER (
            PARTITION BY term_code
            ORDER BY payment_date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS running_total_pesos,
        ROW_NUMBER() OVER (PARTITION BY term_code ORDER BY payment_date DESC) AS rn_desc
    FROM daily_pay
)
SELECT term_code, payment_date, receipt_count, daily_amount, running_total_pesos
FROM running
WHERE rn_desc <= 10
ORDER BY term_code, payment_date;


-- Q5: How much comes in per payment channel per month, and which channel has
-- stopped sending data?

\echo '=== Q5a: Monthly Collections per Payment Channel ==='
SELECT
    d.year_month,
    ch.channel_code,
    COUNT(*)       AS receipt_count,
    SUM(fp.amount) AS collected_pesos
FROM mart.fct_payment fp
JOIN mart.dim_channel ch ON ch.channel_key = fp.channel_key
JOIN shared.dim_date  d  ON d.date_key     = fp.paid_date_key
GROUP BY d.year_month, ch.channel_code
ORDER BY d.year_month, ch.channel_code;

\echo '=== Q5b: Channel Freshness Status (Latest Load Date) ==='
SELECT
    fa.load_id,
    fa.load_date,
    fa.channel_code,
    fa.newest_payment_at,
    fa.days_since_last,
    fa.threshold_days,
    CASE WHEN fa.is_stale THEN 'ALERT: STALE' ELSE 'OK' END AS freshness_status
FROM audit.freshness_alerts fa
WHERE fa.load_id = (SELECT MAX(load_id) FROM audit.load_log)
ORDER BY fa.days_since_last DESC;


-- Evidence 7.1: Shared dimension integration query

\echo '=== Evidence 7.1: Shared Dimension Integration (dim_student -> dim_program -> dim_college) ==='
SELECT
    c.college_code,
    c.college_name,
    p.program_code,
    COUNT(DISTINCT s.student_id) AS distinct_students,
    COUNT(*)                     AS term_bills,
    SUM(f.amount_due)            AS total_assessed,
    SUM(f.amount_paid)           AS total_paid,
    SUM(f.balance)               AS total_balance
FROM mart.fct_term_bill f
JOIN shared.dim_student s ON s.student_key = f.student_key
JOIN shared.dim_program p ON p.program_key = s.program_key
JOIN shared.dim_college c ON c.college_key = p.college_key
GROUP BY c.college_code, c.college_name, p.program_code
ORDER BY c.college_code, p.program_code;
