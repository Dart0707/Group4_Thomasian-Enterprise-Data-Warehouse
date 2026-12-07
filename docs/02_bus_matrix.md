# Enterprise bus matrix

The bus matrix shows which business process uses which dimension. Fill in **your office's row**: put an X under
every dimension your fact table uses, and add your own dimensions in the last column. Put the filled table in your PDF.

| Business process (office) | Fact table | dim_date | dim_term | dim_student | dim_program | dim_college | dim_course | dim_section | Your own dimensions |
|---|---|---|---|---|---|---|---|---|---|
| Enrollment (Registrar) | | | | | | | | | |
| Grading (Grades) | | | | | | | | | |
| Billing and payments (Student Accounts) | fct_term_bill, fct_payment | X | X | X | X | X | | | dim_channel |
| LMS activity (LMS) | | | | | | | | | |
| Admissions and scholarships (Admissions) | | | | | | | | | |
| Facility use (Library) | | | | | | | | | |
| Retail sales (Campus Store case study) | fct_sales | X | X | | | | | | dim_branch, dim_product, dim_customer |

`dim_program` and `dim_college` are reached through `dim_student` (a student belongs to a program, a program to a college).
Mark them with X when your questions group by them.

## Model critique (five sentences)

Each group reads the star schema of the next group and writes five sentences: one thing that is clear, one thing that
could break, one question about the grain, one about a dimension, and one suggestion.

| Your group | You review |
|---|---|
| Project Group 1 | Project Group 2 |
| Project Group 2 | Project Group 3 |
| Project Group 3 | Project Group 4 |
| Project Group 4 | Project Group 5 |
| Project Group 5 | Project Group 6 |
| Project Group 6 | Project Group 1 |

Send your star schema diagram to the group that reviews you through Canvas Inbox, early enough for them to write the
critique before the submission date. Put the critique you wrote, and the one you received, in your PDF.