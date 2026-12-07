"""
Optional BI Dashboard reading the governed_mart view
Student Accounts: Assessment and Payments

Run:
    streamlit run dashboard/app.py
"""

from __future__ import annotations

import io
import os
import subprocess

import pandas as pd
import plotly.express as px
import streamlit as st

st.set_page_config(
    page_title="TEDW Student Accounts Dashboard",
    page_icon="🎓",
    layout="wide",
)


# Database Helper (uses psql --csv so no extra DB driver package is required)

DB_HOST = os.getenv("PGHOST", "localhost")
DB_PORT = os.getenv("PGPORT", "5432")
DB_NAME = os.getenv("PGDATABASE", "tedw")
DB_USER = os.getenv("PGUSER", "postgres")


def run_query(sql: str, password: str | None = None) -> pd.DataFrame:
    env = os.environ.copy()
    if password:
        env["PGPASSWORD"] = password
    cmd = [
        "psql", "-w",
        "-U", DB_USER,
        "-h", DB_HOST,
        "-p", DB_PORT,
        "-d", DB_NAME,
        "--csv",
        "-v", "ON_ERROR_STOP=1",
        "-c", sql,
    ]
    proc = subprocess.run(cmd, env=env, capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or "psql query failed")
    return pd.read_csv(io.StringIO(proc.stdout))



# Sidebar Filters & Connection

with st.sidebar:
    st.header("Filters & Connection")
    pg_pass = st.text_input(
        "PostgreSQL password (leave blank if using pgpass.conf / PGPASSWORD)",
        value=os.getenv("PGPASSWORD", ""),
        type="password",
    )

try:
    load_meta = run_query(
        "SELECT load_id, load_type, load_date::text AS load_date "
        "FROM audit.load_log ORDER BY load_id DESC LIMIT 1;",
        pg_pass or None,
    )
    gov_df = run_query(
        "SELECT * FROM mart.v_governed_collections;",
        pg_pass or None,
    )
    daily_df = run_query(
        """
        WITH daily_pay AS (
            SELECT
                t.term_code,
                d.full_date::text AS payment_date,
                SUM(fp.amount) AS daily_amount
            FROM mart.fct_payment fp
            JOIN shared.dim_term t ON t.term_key = fp.term_key
            JOIN shared.dim_date d ON d.date_key = fp.paid_date_key
            GROUP BY t.term_code, d.full_date
        )
        SELECT
            term_code,
            payment_date,
            daily_amount,
            SUM(daily_amount) OVER (
                PARTITION BY term_code ORDER BY payment_date
            ) AS running_total_pesos
        FROM daily_pay
        ORDER BY term_code, payment_date;
        """,
        pg_pass or None,
    )
    channel_df = run_query(
        """
        SELECT
            d.year_month,
            ch.channel_code,
            COUNT(*) AS receipt_count,
            SUM(fp.amount) AS collected_pesos
        FROM mart.fct_payment fp
        JOIN mart.dim_channel ch ON ch.channel_key = fp.channel_key
        JOIN shared.dim_date d ON d.date_key = fp.paid_date_key
        GROUP BY d.year_month, ch.channel_code
        ORDER BY d.year_month, ch.channel_code;
        """,
        pg_pass or None,
    )
    freshness_df = run_query(
        """
        SELECT channel_code, newest_payment_at::text AS newest_payment_at,
               days_since_last, threshold_days, is_stale
        FROM audit.freshness_alerts
        WHERE load_id = (SELECT MAX(load_id) FROM audit.load_log)
        ORDER BY days_since_last DESC;
        """,
        pg_pass or None,
    )
except Exception as exc:
    st.error(f"Could not connect to PostgreSQL `{DB_NAME}` on `{DB_HOST}:{DB_PORT}`: {exc}")
    st.info("Enter your PostgreSQL password in the sidebar or configure %APPDATA%\\postgresql\\pgpass.conf.")
    st.stop()

with st.sidebar:
    all_terms = sorted(gov_df["term_code"].unique().tolist())
    all_colleges = sorted(gov_df["college_code"].unique().tolist())
    sel_terms = st.multiselect("Academic Term", all_terms, default=all_terms)
    sel_colleges = st.multiselect("College", all_colleges, default=all_colleges)

filtered = gov_df[
    gov_df["term_code"].isin(sel_terms) & gov_df["college_code"].isin(sel_colleges)
].copy()

latest_load_date = load_meta["load_date"].iloc[0] if not load_meta.empty else "N/A"
latest_load_type = load_meta["load_type"].iloc[0] if not load_meta.empty else "N/A"


# Header & Headline Governed Metrics (Rule 1 & 2 from 04_dashboard_quick_start.md)

st.title("How Much Tuition Is Assessed, Collected, and Still Unpaid Across Colleges and Terms?")
st.caption(
    f"Student Accounts Data Mart (`mart.v_governed_collections`) · "
    f"Terms: {', '.join(sel_terms) or 'None'} · "
    f"Load Date: {latest_load_date} ({latest_load_type})"
)

total_assessed = float(filtered["assessed_amount"].sum())
total_collected = float(filtered["collected_amount"].sum())
total_unpaid = float(filtered["unpaid_balance"].sum())
collection_rate = (100.0 * total_collected / total_assessed) if total_assessed > 0 else 0.0

k1, k2, k3, k4, k5 = st.columns(5)
k1.metric("Governed: Unpaid Balance", f"₱{total_unpaid:,.2f}")
k2.metric("Assessed Amount", f"₱{total_assessed:,.2f}")
k3.metric("Collected Amount", f"₱{total_collected:,.2f}")
k4.metric("Collection Rate", f"{collection_rate:.2f}%")
k5.metric("Term Bills", f"{len(filtered):,}")

# Freshness Alert Banner (Q5 / Deep Dive)
stale_rows = freshness_df[freshness_df["is_stale"].astype(str).isin(["t", "True", "true"])]
if not stale_rows.empty:
    alerts = ", ".join(
        f"{r.channel_code} ({r.days_since_last} days stale, last payment {r.newest_payment_at})"
        for r in stale_rows.itertuples()
    )
    st.warning(f"Freshness Alert (> {int(stale_rows['threshold_days'].iloc[0])} days threshold on {latest_load_date}): {alerts}")

st.divider()


# Row 1: Q1 (Unpaid Balance by College) & Q2 (Average Days to Full Payment)

c1, c2 = st.columns(2)

with c1:
    q1_df = (
        filtered.groupby("college_code", as_index=False)["unpaid_balance"]
        .sum()
        .sort_values("unpaid_balance", ascending=True)
    )
    fig_q1 = px.bar(
        q1_df,
        x="unpaid_balance",
        y="college_code",
        orientation="h",
        title="Q1: Which College Has the Largest Unpaid Balance?",
        labels={"unpaid_balance": "Unpaid Balance (PHP)", "college_code": "College"},
        text=q1_df["unpaid_balance"].map(lambda v: f"₱{v:,.0f}"),
        color_discrete_sequence=["#1f77b4"],
    )
    fig_q1.update_traces(textposition="outside")
    fig_q1.update_xaxes(rangemode="tozero")
    fig_q1.update_layout(margin=dict(r=60))
    st.plotly_chart(fig_q1, use_container_width=True)

with c2:
    q2_df = (
        filtered[filtered["is_fully_paid"].astype(str).isin(["t", "True", "true"])]
        .groupby("college_code", as_index=False)["days_to_full_payment"]
        .mean()
        .sort_values("days_to_full_payment", ascending=True)
    )
    fig_q2 = px.bar(
        q2_df,
        x="days_to_full_payment",
        y="college_code",
        orientation="h",
        title="Q2: How Fast Are Bills Fully Paid per College (Avg Days)?",
        labels={"days_to_full_payment": "Average Days to Full Payment", "college_code": "College"},
        text=q2_df["days_to_full_payment"].map(lambda v: f"{v:.1f} d"),
        color_discrete_sequence=["#2ca02c"],
    )
    fig_q2.update_traces(textposition="outside")
    fig_q2.update_xaxes(rangemode="tozero")
    fig_q2.update_layout(margin=dict(r=50))
    st.plotly_chart(fig_q2, use_container_width=True)

# ---------------------------------------------------------------------------
# Row 2: Q3 (Bill Status Share per Term) & Q4 (Running Total of Payments)
# ---------------------------------------------------------------------------
c3, c4 = st.columns(2)

with c3:
    q3_df = filtered.groupby(["term_code", "payment_status"], as_index=False).size().rename(columns={"size": "bills"})
    term_totals = q3_df.groupby("term_code")["bills"].transform("sum")
    q3_df["share_pct"] = 100.0 * q3_df["bills"] / term_totals
    fig_q3 = px.bar(
        q3_df,
        x="term_code",
        y="share_pct",
        color="payment_status",
        barmode="group",
        title="Q3: What Share of Bills Is Fully Paid vs Partly Paid per Term?",
        labels={"term_code": "Term", "share_pct": "Share of Bills (%)", "payment_status": "Status"},
        text=q3_df["share_pct"].map(lambda v: f"{v:.1f}%"),
        color_discrete_map={"Fully Paid": "#2ca02c", "Partly Paid": "#ff7f0e", "Unpaid": "#d62728"},
    )
    fig_q3.update_traces(textposition="outside")
    fig_q3.update_yaxes(range=[0, 105])
    st.plotly_chart(fig_q3, use_container_width=True)

with c4:
    q4_df = daily_df[daily_df["term_code"].isin(sel_terms)].copy()
    fig_q4 = px.line(
        q4_df,
        x="payment_date",
        y="running_total_pesos",
        color="term_code",
        title="Q4: What Is the Running Total of Payments per Day Within Each Term?",
        labels={"payment_date": "Payment Date", "running_total_pesos": "Cumulative Collections (PHP)", "term_code": "Term"},
    )
    fig_q4.update_yaxes(rangemode="tozero")
    st.plotly_chart(fig_q4, use_container_width=True)


# Row 3: Q5 (Monthly Collections by Payment Channel)

fig_q5 = px.bar(
    channel_df,
    x="year_month",
    y="collected_pesos",
    color="channel_code",
    barmode="group",
    title="Q5: How Much Comes In per Payment Channel per Month?",
    labels={"year_month": "Month", "collected_pesos": "Collected Amount (PHP)", "channel_code": "Channel"},
    color_discrete_map={"CASHIER": "#1f77b4", "ONLINE": "#9467bd", "BANK": "#8c564b"},
)
fig_q5.update_yaxes(rangemode="tozero")
st.plotly_chart(fig_q5, use_container_width=True)

with st.expander("View College / Program / Term Breakdown (from mart.v_governed_collections)"):
    summary_tbl = (
        filtered.groupby(["college_code", "program_code", "term_code"], as_index=False)
        .agg(
            bills=("assessment_id", "count"),
            assessed_amount=("assessed_amount", "sum"),
            collected_amount=("collected_amount", "sum"),
            unpaid_balance=("unpaid_balance", "sum"),
        )
        .sort_values(["college_code", "program_code", "term_code"])
    )
    st.dataframe(summary_tbl, use_container_width=True, hide_index=True)

st.caption(
    "Source view: `mart.v_governed_collections` | "
    f"Active filters: Terms={', '.join(sel_terms) or 'None'}, Colleges={', '.join(sel_colleges) or 'None'} | "
    "Governed metric definition: `unpaid_balance = assessed_amount - collected_amount` "
    "(`amount_due - amount_paid` on `mart.fct_term_bill`)."
)
