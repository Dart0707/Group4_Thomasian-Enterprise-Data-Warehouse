# TEDW office pack: Student Accounts: assessment and payments

CSELEC1C Data Warehousing · Course Project: Thomasian Enterprise Data Warehouse · assigned to **Project Group 3**

Everything your group needs to build this office's data mart is in this folder. Make a new GitHub repository
for your group, copy this folder into it, and work there. The data is practice data made for this course.
It is not real student data.

## What you are given, and what you build

| Given | Where |
|---|---|
| The shared dimensions every mart uses, already loaded with data | `shared/01_shared_dimensions.sql` |
| Your office's raw source data (SQL for `psql`, and the same rows as CSV) | `source/01_accounts_source.sql`, `source/csv/` |
| A change batch that arrives after your first load | `source/02_accounts_changes.sql` |
| What each source column means and what counts as valid | `docs/00_source_data_dictionary.md` |
| The class standards every group follows | `docs/01_team_contract.md` |
| The bus matrix to fill in your row | `docs/02_bus_matrix.md` |
| What to put in your PDF, criterion by criterion | `docs/03_evidence_checklist.md` |
| How to start a dashboard tool (the dashboard is optional) | `docs/04_dashboard_quick_start.md` |
| Templates | `docs/05_lineage_template.md`, `docs/06_runbook_template.md`, `docs/07_peer_evaluation_form.md` |
| The words used in the project, in plain terms | `docs/08_glossary.md` |

There is **no pre-made mart**. Staging, cleaning, the fact and your own dimensions, the tests, the loads,
the queries, the governed metric, security and the runbook are your work. Reuse the patterns you built in the
Campus Store case study.

## Set up (10 minutes)

You need PostgreSQL 16 with `psql`. In a terminal, inside this folder (not inside `psql`):

```
createdb tedw
psql -d tedw -f shared/01_shared_dimensions.sql
psql -d tedw -f source/01_accounts_source.sql
psql -d tedw
```

Each file prints row counts when it finishes. To start over at any time: `dropdb tedw`, then run the commands again.

**Rules for the source.** Schema `src` is the office's system. Read from it, never edit it by hand. Only the
numbered files change it. Run each of them **once**, in order.

**Rules for the shared dimensions.** Schema `shared` is the same for all six groups. Use its keys in your fact.
Do not change its keys or codes. If you think something in it is wrong, tell your teacher.

## What happens in the source, and when

| File | What happened | You use it for |
|---|---|---|
| `source/01_accounts_source.sql` | The first extract. Load date to use: **2026-06-07** | First full load, cleaning, tests, audit totals |
| `source/02_accounts_changes.sql` | New payments on bills that still had a balance, and a few payments the cashier corrected (the same `payment_id`, new amount, newer `updated_at`). | Incremental (CDC) load. Write down your watermark **before** you run it |
| A third file, given in class on presentation day | The office's system is upgraded. You are not told what changes. | **Long Test 4**, taken by your group right after the presentations. It is not part of the project PDF |

## Your mart

**Fact table.** `fct_term_bill`, an **accumulating snapshot**. Grain: **one row per student per term bill.** The row is updated as payments arrive.

**Facts.** `amount_due`, `amount_paid`, `balance`, `payment_count`, and the milestone dates `assessed_date_key`, `first_payment_date_key`, `last_payment_date_key`, `fully_paid_date_key` (empty until it happens), with `days_to_full_payment`.

**Dimensions.** `dim_student`, `dim_term`, `dim_date` (one role per milestone date). All are shared. You may keep a small `fct_payment` (one row per payment) underneath to build the snapshot from.

This is the starting point, not the finished design. The star schema, the SCD type of each attribute and
the reasons are your group's work (Data Architect).

## Business questions

Your mart must answer five questions. Start from these. You may replace up to two with your own.

| # | Question |
|---|---|
| Q1 | How much is assessed, paid and still unpaid per college, per program and per term, with a subtotal at each level and a grand total? |
| Q2 | How fast are bills paid? Average days from assessment to full payment per college. |
| Q3 | What share of bills is fully paid, partly paid and not paid at all in each term? |
| Q4 | What is the running total of payments per day within each term? |
| Q5 | How much comes in per payment channel per month, and which channel has stopped sending data? |

At least one answer must use `ROLLUP` or `CUBE` with subtotals checked against the grand total, and at least
one must use a window function.

## Your deep-dive topic

**Audit totals that reconcile, reject handling and a freshness alert.** Show source = loaded + rejected + duplicates removed, in rows and in pesos, after the first load and again after file 02. Show the reject table grouped by reason. Show the freshness alert firing: which channel is stale on the load date, and by how many days.

The deep dive is graded inside the rubric criterion it belongs to. `docs/03_evidence_checklist.md` says where.

## Row-level security for this mart

One policy is enough: a college accountant role that sees only the bills of students in that college. Test it by connecting as that role.

## How you know your numbers are right

You are not given the expected totals. Your proof is your own audit query: source rows = loaded rows
+ rejected rows + duplicates removed, and every difference is explained. Run it after every load.
Your teacher has the expected counts for each step and will compare.

## Files in `source/csv/`

- `assessments.csv`
- `payments.csv`
- `payments_changes.csv`

The CSV files hold the same rows as the SQL files. Use them if your group loads with dbt or Python.
An empty value in a CSV arrives as `NULL` in the database.
