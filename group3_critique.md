# Student Accounts — Project Design (Sections 2.1–2.4)

#### 2.1 Fact Table Grain and Type
- **Primary Fact (`mart.fct_term_bill`):** **Accumulating snapshot** fact table. **Grain:** *one row per student per term bill (`assessment_id`).* Rows are inserted when a student is assessed and updated in place as payments arrive or are corrected.
- **Supporting Fact (`mart.fct_payment`):** **Transaction** fact table. **Grain:** *one row per valid payment official receipt (`payment_id`).* Used to maintain exact payment-level channel/date attribution and feed the accumulating snapshot.

**Explanation:** The fact table is modeled as an accumulating snapshot because each row is updated as payments arrive, allowing the group to track the progress of a term bill from assessment to full payment. It records the amount due, amount paid, outstanding balance, payment count, and milestone dates associated with the bill.

### 2.2 Constellation Schema Diagram 

```mermaid
erDiagram
    SHARED_DIM_COLLEGE ||--o{ SHARED_DIM_PROGRAM : contains
    SHARED_DIM_PROGRAM ||--o{ SHARED_DIM_STUDENT : enrolls
    SHARED_DIM_STUDENT ||--o{ MART_FCT_TERM_BILL : billed_to
    SHARED_DIM_TERM ||--o{ MART_FCT_TERM_BILL : in_term
    SHARED_DIM_DATE ||--o{ MART_FCT_TERM_BILL : assessed_due_first_last_full

    SHARED_DIM_STUDENT ||--o{ MART_FCT_PAYMENT : paid_by
    SHARED_DIM_TERM ||--o{ MART_FCT_PAYMENT : for_term
    SHARED_DIM_DATE ||--o{ MART_FCT_PAYMENT : paid_on
    MART_DIM_CHANNEL ||--o{ MART_FCT_PAYMENT : via_channel

    MART_FCT_TERM_BILL {
        bigint term_bill_key PK
        text assessment_id UK "Degenerate dim"
        int student_key FK
        int term_key FK
        int assessed_date_key FK
        int due_date_key FK
        int first_payment_date_key FK
        int last_payment_date_key FK
        int fully_paid_date_key FK
        smallint units
        numeric tuition
        numeric misc_fees
        numeric discount
        numeric amount_due
        numeric amount_paid
        numeric balance
        int payment_count
        int days_to_full_payment
        text payment_status
        boolean is_fully_paid
    }
    MART_FCT_PAYMENT {
        bigint payment_key PK
        text payment_id UK "Degenerate dim"
        text assessment_id
        int student_key FK
        int term_key FK
        int paid_date_key FK
        int channel_key FK
        timestamp paid_at
        numeric amount
    }
    MART_DIM_CHANNEL {
        int channel_key PK
        text channel_code UK
        text channel_name
        text channel_type
    }
```
Note to Group 3: Please provide a structured critque on our constellation schema compomising of five sentences: one thing that is clear, one thing that could break, one question about the grain, one about a dimension, and one suggestion.

### 2.3 Dimension Attributes and SCD Types *(Joshua Miguel Sales — Data Architect)*

| Dimension | Attribute | SCD Type | Reason |
|---|---|---|---|
| `shared.dim_student` | `program_key`, `year_level` | **Type 2** | Students shift programs or advance year levels; historical bills and payments must stay attributed to the program/year valid on the transaction date (`valid_from <= day < valid_to`). |
| `shared.dim_student` | `full_name` | **Type 1** | Name spelling corrections should overwrite without fragmenting student history. |
| `shared.dim_term` | `term_code`, `academic_year`, `term_name`, `start_date`, `end_date` | **Type 1** | Academic term definitions are fixed reference metadata per semester. |
| `shared.dim_date` | `full_date`, `year_month`, `is_weekend`, `is_exam_week`, `term_key` | **Type 0 / Static** | Calendar dates and attributes are immutable once generated. |
| `shared.dim_program` / `dim_college` | `program_code`, `program_name`, `college_code`, `college_name` | **Type 1** | Official university code/label corrections overwrite in place. |
| `mart.dim_channel` | `channel_code`, `channel_name`, `channel_type` | **Type 1** | Payment channel labels (`CASHIER`, `ONLINE`, `BANK`) are small reference descriptions; renames overwrite in place. |

### 2.4 Enterprise Bus Matrix *(Joshua Miguel Sales — Data Architect)*
Filled in [docs/02_bus_matrix.md](02_bus_matrix.md):

| Business process (office) | Fact table | dim_date | dim_term | dim_student | dim_program | dim_college | dim_course | dim_section | Your own dimensions |
|---|---|---|---|---|---|---|---|---|---|
| Billing and payments (Student Accounts) | `fct_term_bill`, `fct_payment` | X | X | X | X | X | | | `dim_channel` |