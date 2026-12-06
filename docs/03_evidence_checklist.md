# Evidence checklist for `GroupName_TEDW.pdf`

One PDF, in this order. For each item show the query or command and its output (screenshot or pasted text), then one
or two sentences on what it proves. Write the name and role of the member who did it.

**Page 1:** group name, office, members and roles, and the link to your GitHub repository.
**Page 2:** the signed team contract (`docs/01_team_contract.md`).

This is the **minimum** for full marks in each criterion. Doing less loses points. Doing more is welcome, not required.

## 1. Requirements and architecture choice (10 points)

| # | Show this |
|---|---|
| 1.1 | Your office, the scope of your mart in two or three sentences, and your 5 business questions. |
| 1.2 | A half-page ADR: Kimball, Inmon or Data Vault, which one you chose and why, and one option you turned down. |

## 2. Dimensional model and SCD design (15 points)

| # | Show this |
|---|---|
| 2.1 | The grain of your fact table in one sentence, and its type (transaction, periodic snapshot, accumulating snapshot, factless). |
| 2.2 | Your star schema diagram. |
| 2.3 | A table of your dimension attributes with the SCD type of each (Type 1 or Type 2) and one reason. |
| 2.4 | Your row of the bus matrix (`docs/02_bus_matrix.md`). |
| 2.5 | The five-sentence critique you wrote for the next group, and the one you received. |
| 2.6 | *Admissions and Library deep dive:* the mini-dimension (Admissions) or the junk and degenerate dimensions (Library), with sample rows. |

## 3. Loading, quality and change handling (25 points)

| # | Show this |
|---|---|
| 3.1 | **Staging.** Row counts of each `src` table next to its `stg_` table. They are equal. |
| 3.2 | **Cleaning rules.** A table of your rules: the problem, fix or reject, and how many rows each rule touched. |
| 3.3 | **Fact load.** Row count of your fact table. A query that proves no fact row has a missing key, and that every key exists in its dimension. |
| 3.4 | **Audit totals.** Source rows = loaded + rejected + duplicates removed, with every difference explained. |
| 3.5 | **Tests.** Your test results table with at least one test each of completeness, validity, uniqueness and freshness. |
| 3.6 | **Rejects.** The reject table grouped by reason, and 3 sample rows. |
| 3.7 | **Incremental load (file 02).** Watermark before and after. Rows picked up, split into inserted and updated. One changed row before and after. Audit totals again. |
| 3.8 | **Ready for a schema change.** A query on `information_schema.columns` that lists the columns of your source tables next to the columns your staging expects, so that a new or missing column shows up at once. You will use it in Long Test 4. |
| 3.9 | **Rerun.** Totals before and after running the whole load again: equal. |
| 3.10 | *Grades, Student Accounts and Registrar deep dive:* the evidence named in your README under "Your deep-dive topic". |

## 4. Physical design and performance (10 points)

| # | Show this |
|---|---|
| 4.1 | One business question's plan with `EXPLAIN (ANALYZE, BUFFERS)` before any tuning: the join method, the buffers, the time. |
| 4.2 | One improvement (an index, a partition or a summary table) and the plan after it. |
| 4.3 | A two-row table: before and after, buffers and time. One sentence comparing your fact table with the 500,000-row fact table in `lecture7_db.sql`. |
| 4.4 | *LMS deep dive:* the partition or index benchmark, and the count of late events a watermark on `event_ts` would miss. |

## 5. Analytical SQL, semantic model and BI (15 points)

| # | Show this |
|---|---|
| 5.1 | Three of your business questions answered in SQL with outputs. One uses `ROLLUP` or `CUBE`, one uses a window function. |
| 5.2 | For the `ROLLUP` or `CUBE` answer: the check that subtotals add up to the grand total. |
| 5.3 | **One governed metric.** Its definition in one place (a view in schema `mart`). Two different queries that read the view and agree on the total. |
| 5.4 | **Dashboard (optional).** Not needed for full marks. If you build one: a screenshot with charts that read your governed metric, and the export or project file in your repository. |

## 6. Governance, security and recovery (15 points)

| # | Show this |
|---|---|
| 6.1 | **Row-level security.** The role, grants and policy. The same query run as that role and as the owner, with different results. |
| 6.2 | **Lineage.** One diagram from the source files to your metric view (`docs/05_lineage_template.md`). |
| 6.3 | **Recovery drill.** Backup command, size and time. What you broke. Restore command and time. Totals before and after. |
| 6.4 | **Runbook.** One page (`docs/06_runbook_template.md`). |

## 7. Integration and teamwork (10 points)

| # | Show this |
|---|---|
| 7.1 | A query that joins your fact to `shared.dim_student`, `shared.dim_program` and `shared.dim_college` and returns sensible numbers. The shared keys are unchanged. |
| 7.2 | A screenshot of your repository's merged pull requests: at least one per member, each reviewed by another member. |
| 7.3 | The commands from your README run on a laptop that never had the project, with the last lines of output. |

## Bonus: one enterprise question (up to 5 points)

Answer one question that needs two offices: yours and one other. Load the other office's pack into your database
(its source tables have different names, so both fit in `src`), clean only the columns you need, and join through the
shared dimensions. Show the query, the output and two sentences on what it says. You also show it in your presentation.

- Do students with unpaid balances log in to the LMS less? (Student Accounts + LMS)
- Do scholars keep better grades than non-scholars? (Admissions + Grades)
- Does library use rise before exams, and does it go with better grades? (Library + Grades)
- Registrar: any question that joins enrollment with one other office, for example: do students with a heavier unit load submit late more often?

## Last page

Each member: three lines. What I built, what broke, what I would change.
