# TEDW team contract (version 1)

One page of standards that all six groups follow, so that the six marts join into one warehouse.
Read it, write your group name and every member's name at the bottom, and put the signed page in your PDF.

| Item | Standard |
|---|---|
| Database | PostgreSQL 16. One database per group, named `tedw` |
| Schemas | `src` source (read only) · `stg` staging · `int` intermediate · `mart` your mart · `shared` shared dimensions · `rej` rejects · `audit` load log, watermarks, test results |
| Table prefixes | `stg_` staging, `int_` intermediate, `dim_` dimension, `fct_` fact |
| Shared dimensions | `shared.dim_date`, `dim_term`, `dim_college`, `dim_program`, `dim_student`, `dim_course`, `dim_section`. Given in `shared/01_shared_dimensions.sql`. Nobody changes their keys or codes |
| Surrogate keys | Whole numbers made by the warehouse. Source codes are kept as columns, never used as keys |
| `date_key` | The date as a number: `20260317` |
| `term_key`, term code | `20251` for term `2025-1`. Term codes are `2025-1`, `2025-2`, `2025-3` |
| Unknown or not applicable | Key `-1` in `dim_term`, `dim_student`, `dim_course`, `dim_section` |
| Student id | Trimmed, upper case, `S` + 7 digits, for example `S2024101` |
| Colleges | Exactly 5: `CCS`, `CoE`, `CBA`, `CAL`, `CoS` |
| A "current" row | `is_current = true` and `valid_to = 9999-12-31` |
| Finding a Type 2 row | By the business key **and** the day: `valid_from` ≤ day < `valid_to` |
| Facts | Additive measures are stored as numbers, never as text. Money is `numeric(12,2)` in pesos |
| Rejects | A row that a rule cannot fix goes to a `rej` table with the reason. Nobody guesses a value |
| Audit rule | Source rows = loaded + rejected + duplicates removed, after every load |
| Code | In the group's GitHub repository. Every member has commits. Changes reach the main branch through a pull request that another member reviews |
| README | Lists the commands, in order, that rebuild the mart on a fresh laptop |

**Changing a shared dimension.** Only the Registrar group applies changes to `shared.dim_student` (its deep-dive topic),
and only in its own database. The other groups do not need that change to finish.

**Group:** Group 4   **Office:** Student Accounts: assessment and payments

| Member | Role | Signature or typed name | Date |
|---|---|---|---|
| Joshua Miguel Sales | Data Architect | Joshua Miguel Sales | December 12, 2026 |
| Dartagnan Philippe Barcelon | ETL Engineer | Dartagnan Philippe Barcelon | December 12, 2026 |
| Jan Enzo Bactad | Data Steward | Jan Enzo Bactad | December 12, 2026|
| Miguel Andrei Acerda | Performance Tuner | Miguel Andrei Acerda | December 12, 2026 |
| Jaycee Dela Rosa | Query Analyst | Jaycee Dela Rosa | December 12, 2026 |

In a 4-member group the Data Architect also covers the Data Steward.