# Data Lineage — Student Accounts: Assessment and Payments (Group 4)

End-to-end lineage from raw extract files to governed metric view, analytical queries, and Streamlit dashboard, including quality test checkpoints and CDC watermark tracking.

```mermaid
flowchart LR
    S1["source/01_accounts_source.sql"] --> SRC_A["src.assessments"]
    S1 --> SRC_P["src.payments"]
    S2["source/02_accounts_changes.sql"] --> SRC_P

    SRC_A --> STG_A["stg.stg_assessments"]
    SRC_P --> STG_P["stg.stg_payments"]

    WM["audit.watermarks (src.payments)"] -.->|"CDC filter: updated_at > watermark"| INT_P
    STG_A -->|"Dedup + clean + recompute total_due"| INT_A["int.int_assessments_clean"]
    STG_A -->|"Invalid rows"| REJ_A["rej.rej_assessments"]
    STG_P -->|"Exact dedup + clean + bill match"| INT_P["int.int_payments_clean"]
    STG_P -->|"Bad amount / orphan rows"| REJ_P["rej.rej_payments"]

    INT_P -->|"Upsert receipts"| FCT_P["mart.fct_payment"]
    DIM_CH["mart.dim_channel"] --> FCT_P
    SH_S["shared.dim_student (SCD2)"] --> FCT_P
    SH_T["shared.dim_term"] --> FCT_P
    SH_D["shared.dim_date"] --> FCT_P

    INT_A -->|"Accumulating snapshot"| FCT_B["mart.fct_term_bill"]
    FCT_P -->|"Aggregate payments & milestones"| FCT_B
    SH_S --> FCT_B
    SH_T --> FCT_B
    SH_D --> FCT_B
    SH_P["shared.dim_program & shared.dim_college"] --> SH_S

    FCT_B -->|"Single governed metric definition (security_invoker + RLS)"| VIEW["mart.v_governed_collections"]
    VIEW --> MV["mart.mv_college_program_term_summary"]
    VIEW --> Q["sql/03_business_questions.sql (Q1-Q5)"]
    VIEW --> BI["dashboard/app.py (Streamlit BI)"]
    FCT_P --> Q
    FCT_P --> BI

    STG_P -.->|"DQ Tests: completeness, validity, uniqueness, reconciliation, freshness"| TST["audit.test_results & audit.load_log"]
    FCT_B -.-> TST
    FCT_P -.->|"14-day channel staleness check"| FR["audit.freshness_alerts"]
```