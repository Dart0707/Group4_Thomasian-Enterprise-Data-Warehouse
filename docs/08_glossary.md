# Words used in the project

| Word | What it means | Example |
|---|---|---|
| Conformed (shared) dimension | A dimension that several marts use with the same keys and codes, so their facts can be compared | `shared.dim_student` is used by all six marts |
| Transaction fact | One row per event, added when the event happens and not changed after | one enrollment, one grade, one LMS event |
| Periodic snapshot fact | One row per thing per period, taken on a schedule whether or not anything happened | one row per facility per day |
| Accumulating snapshot fact | One row per process with several milestone dates. The row is **updated** as each milestone is reached | one applicant: applied, exam, result, confirmed, enrolled |
| Factless fact | A fact table with keys and no measure. You count its rows | one row per student visit to the library |
| Degenerate dimension | An id from the source kept in the fact row as a column, with no dimension table of its own | a receipt number, a visit id |
| Junk dimension | One small dimension that holds several unrelated flags or codes, one row per combination that occurs | visit purpose and a yes or no flag |
| Mini-dimension | A small dimension split off from a large one to hold attributes that change often or are stored as bands | score band and feeder school of an applicant |
| SCD Type 1 | A changed attribute is overwritten. No history | fixing a misspelt name |
| SCD Type 2 | A change closes the old row (`valid_to`, `is_current = false`) and adds a new row with a new key. History is kept | a student shifts program |
| Watermark | The newest change time you have already loaded. The next load reads only rows after it | `max(updated_at)` saved in an `audit` table |
| Late-arriving row | A row whose business date is old but which reaches you after you loaded that date | a grade posted two weeks late |
| Partition | One table stored as several pieces by a key such as month, so a query reads only the pieces it needs | LMS events partitioned by month |
| Governed metric | A measure defined once, in one place, that every query and chart reuses | net sales in the case study |
