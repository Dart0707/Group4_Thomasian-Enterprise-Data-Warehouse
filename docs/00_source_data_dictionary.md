# Source data dictionary: Student Accounts: assessment and payments

Everything in schema `src` is text, exactly as the extract arrived. An empty value arrives as `NULL`.
The office's rules below say what **valid** data looks like. Not every row follows them. Finding the rows that do not is part of your first load.

For each problem you find, decide: can a rule fix it safely (**fix**), or not (**reject**)? A row that cannot be fixed by a rule goes to your reject table with a reason. Do not guess a value.

## src.assessments: one row per student per term bill

| Column | Meaning | Office's rule |
|---|---|---|
| `assessment_id` | the bill's id | after cleaning, one row per student and term |
| `student_id, academic_term` | who and when | student id to the class standard; the term is typed in several ways |
| `assessed_on` | date of the bill | exported in more than one format |
| `units` | units enrolled |  |
| `tuition, misc_fees, discount` | pesos | some exports add a currency label or a thousands comma |
| `total_due` | pesos to pay | must equal tuition + misc_fees − discount. If it does not, the three parts are right and `total_due` is wrong: recompute it |
| `due_date` | last day to pay in full |  |
| `updated_at` | last write |  |

## src.payments: one row per payment (official receipt)

| Column | Meaning | Office's rule |
|---|---|---|
| `payment_id` | official receipt number | one row per receipt |
| `student_id, academic_term` | which bill it pays | there must be a bill for that student. A payment with no bill cannot be applied |
| `paid_at` | date and time | exported in more than one format |
| `amount` | pesos paid | a number greater than 0; some exports add a currency label or a thousands comma |
| `channel` | `CASHIER`, `ONLINE` or `BANK` |  |
| `updated_at` | last time the cashier system wrote this row | always `YYYY-MM-DD HH:MM:SS`. Safe to use as a watermark |

## More rules

- The cashier system sometimes sends the same row more than once. If the copies are exactly equal, keep one.
- A payment whose amount is not a number greater than 0, or that has no bill, cannot be fixed by a rule. Reject it with a reason.
- Audit rule: source payments = loaded + rejected + duplicates removed, in rows and in pesos. Every peso of difference must be explained.
- **Freshness:** every channel sends payments every week in term time. A channel whose newest payment is more than 14 days older than the load date is **stale**. Load date: **2026-06-07**.

## Keys from the shared dimensions

- `student_key`: find the row of `shared.dim_student` for the student id **and** the day: `valid_from` ≤ day < `valid_to`. A student who shifted program has two rows.
- `date_key` is the date as a number (`20260317`). `term_key` is the term as a number (`20251`). `-1` means none.
- `course_key` and `section_key` come from `shared.dim_course` and `shared.dim_section`. `-1` means none.
