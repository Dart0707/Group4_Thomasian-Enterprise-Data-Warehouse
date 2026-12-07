\set ON_ERROR_STOP on
SET client_min_messages = warning;

BEGIN;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'role_ccs_accountant') THEN
        CREATE ROLE role_ccs_accountant LOGIN PASSWORD 'ccs_pass';
    END IF;
END;
$$;

GRANT USAGE ON SCHEMA mart, shared TO role_ccs_accountant;
GRANT SELECT ON mart.fct_term_bill, mart.fct_payment, mart.dim_channel,
                 mart.v_governed_collections, mart.mv_college_program_term_summary
    TO role_ccs_accountant;
GRANT SELECT ON shared.dim_student, shared.dim_program, shared.dim_college,
                 shared.dim_term, shared.dim_date
    TO role_ccs_accountant;

ALTER TABLE mart.fct_term_bill ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS p_ccs_accountant_only ON mart.fct_term_bill;
CREATE POLICY p_ccs_accountant_only
    ON mart.fct_term_bill
    FOR SELECT
    TO role_ccs_accountant
    USING (
        EXISTS (
            SELECT 1
            FROM shared.dim_student s
            JOIN shared.dim_program p ON p.program_key = s.program_key
            JOIN shared.dim_college c ON c.college_key = p.college_key
            WHERE s.student_key = mart.fct_term_bill.student_key
              AND c.college_code = 'CCS'
        )
    );

COMMIT;

\echo '=== 6.1 RLS Verification: Running identical query as owner (postgres) ==='
SELECT
    CURRENT_USER AS running_as,
    college_code,
    COUNT(*) AS bills,
    SUM(assessed_amount) AS total_assessed,
    SUM(unpaid_balance)  AS total_unpaid
FROM mart.v_governed_collections
GROUP BY college_code
ORDER BY college_code;

\echo '=== 6.1 RLS Verification: Running identical query as role_ccs_accountant ==='
SET ROLE role_ccs_accountant;
SELECT
    CURRENT_USER AS running_as,
    college_code,
    COUNT(*) AS bills,
    SUM(assessed_amount) AS total_assessed,
    SUM(unpaid_balance)  AS total_unpaid
FROM mart.v_governed_collections
GROUP BY college_code
ORDER BY college_code;
RESET ROLE;