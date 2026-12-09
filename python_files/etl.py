"""
TEDW Group 4 - Student Accounts: Assessment and Payments
Python ETL & Warehouse Runner (orchestrates PostgreSQL SQL pipeline via psql).

Usage:
    python python_files/etl.py setup               # Create schemas/tables/functions + governed view
    python python_files/etl.py load1               # Run Load 1 (load_date=2026-06-07) + tests
    python python_files/etl.py apply-changes       # Apply source/02_accounts_changes.sql to src
    python python_files/etl.py load2               # Run Load 2 CDC (load_date=2026-06-09) + tests
    python python_files/etl.py rerun               # Run idempotent rerun check
    python python_files/etl.py analytics           # Run Q1-Q5 & governed metric verification
    python python_files/etl.py tune                # Apply indexes + summary MV + EXPLAIN ANALYZE
    python python_files/etl.py rls                 # Apply & verify Row-Level Security
    python python_files/etl.py full-rebuild        # Drop/recreate DB from scratch and run all steps
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
SQL_DIR = ROOT_DIR / "sql"
SHARED_SQL = ROOT_DIR / "shared" / "01_shared_dimensions.sql"
SOURCE_01_SQL = ROOT_DIR / "source" / "01_accounts_source.sql"
SOURCE_02_SQL = ROOT_DIR / "source" / "02_accounts_changes.sql"
SOURCE_03_SQL = ROOT_DIR / "source" / "03_accounts_schema_change.sql"


def build_env(password: str | None) -> dict[str, str]:
    env = os.environ.copy()
    if password:
        env["PGPASSWORD"] = password
    return env


def run_psql_file(
    sql_path: Path,
    *,
    db: str,
    host: str,
    port: str,
    user: str,
    env: dict[str, str],
    variables: dict[str, str] | None = None,
) -> None:
    cmd = ["psql", "-w", "-U", user, "-h", host, "-p", port, "-d", db, "-v", "ON_ERROR_STOP=1"]
    if variables:
        for k, v in variables.items():
            cmd.extend(["-v", f"{k}={v}"])
    cmd.extend(["-f", str(sql_path)])
    print(f"\n>>> Running: {' '.join(cmd)}")
    subprocess.run(cmd, cwd=ROOT_DIR, env=env, check=True)


def run_psql_cmd(
    sql_text: str,
    *,
    db: str,
    host: str,
    port: str,
    user: str,
    env: dict[str, str],
) -> None:
    cmd = ["psql", "-w", "-U", user, "-h", host, "-p", port, "-d", db, "-v", "ON_ERROR_STOP=1", "-c", sql_text]
    print(f"\n>>> Executing SQL on {db}: {sql_text}")
    subprocess.run(cmd, cwd=ROOT_DIR, env=env, check=True)


def main() -> int:
    parser = argparse.ArgumentParser(description="TEDW Student Accounts ETL Runner")
    parser.add_argument(
        "action",
        choices=[
            "setup",
            "load1",
            "apply-changes",
            "load2",
            "rerun",
            "test",
            "analytics",
            "tune",
            "rls",
            "full-rebuild",
        ],
        help="Pipeline stage to execute",
    )
    parser.add_argument("--db", default=os.getenv("PGDATABASE", "tedw"))
    parser.add_argument("--host", default=os.getenv("PGHOST", "localhost"))
    parser.add_argument("--port", default=os.getenv("PGPORT", "5432"))
    parser.add_argument("--user", default=os.getenv("PGUSER", "postgres"))
    parser.add_argument("--password", default=os.getenv("PGPASSWORD"))
    parser.add_argument("--load-date", default=None, help="Override load_date (YYYY-MM-DD)")
    args = parser.parse_args()

    env = build_env(args.password)
    conn = dict(db=args.db, host=args.host, port=args.port, user=args.user, env=env)

    if args.action == "full-rebuild":
        run_psql_cmd(
            f"SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '{args.db}' AND pid <> pg_backend_pid();",
            db="postgres", host=args.host, port=args.port, user=args.user, env=env,
        )
        run_psql_cmd(f"DROP DATABASE IF EXISTS {args.db};", db="postgres", host=args.host, port=args.port, user=args.user, env=env)
        run_psql_cmd(f"CREATE DATABASE {args.db};", db="postgres", host=args.host, port=args.port, user=args.user, env=env)
        run_psql_file(SHARED_SQL, **conn)
        run_psql_file(SOURCE_01_SQL, **conn)
        run_psql_file(SQL_DIR / "00_schema_setup.sql", **conn)
        run_psql_file(SQL_DIR / "02_governed_metric.sql", **conn)
        run_psql_file(SQL_DIR / "01_stage_clean_and_load.sql", variables={"load_date": args.load_date or "2026-06-07"}, **conn)
        run_psql_file(SQL_DIR / "04_tests_and_audit.sql", **conn)
        run_psql_file(SOURCE_02_SQL, **conn)
        run_psql_file(SQL_DIR / "01_stage_clean_and_load.sql", variables={"load_date": args.load_date or "2026-06-09"}, **conn)
        run_psql_file(SOURCE_03_SQL, **conn)
        run_psql_file(SQL_DIR / "01_stage_clean_and_load.sql", variables={"load_date": args.load_date or "2026-06-15"}, **conn)
        run_psql_file(SQL_DIR / "04_tests_and_audit.sql", **conn)
        run_psql_file(SQL_DIR / "05_performance_tuning.sql", **conn)
        run_psql_file(SQL_DIR / "06_rls_security.sql", **conn)
        run_psql_file(SQL_DIR / "03_business_questions.sql", **conn)
    elif args.action == "setup":
        run_psql_file(SQL_DIR / "00_schema_setup.sql", **conn)
        run_psql_file(SQL_DIR / "02_governed_metric.sql", **conn)
    elif args.action == "load1":
        run_psql_file(SQL_DIR / "01_stage_clean_and_load.sql", variables={"load_date": args.load_date or "2026-06-07"}, **conn)
        run_psql_file(SQL_DIR / "04_tests_and_audit.sql", **conn)
    elif args.action == "apply-changes2":
        run_psql_file(SOURCE_02_SQL, **conn)
    elif args.action == "apply-changes3":
        run_psql_file(SOURCE_03_SQL, **conn)
    elif args.action == "load2":
        run_psql_file(SQL_DIR / "01_stage_clean_and_load.sql", variables={"load_date": args.load_date or "2026-06-09"}, **conn)
        run_psql_file(SQL_DIR / "04_tests_and_audit.sql", **conn)
    elif args.action == "load3":
            run_psql_file(SQL_DIR / "01_stage_clean_and_load.sql", variables={"load_date": args.load_date or "2026-06-15"}, **conn)
            run_psql_file(SQL_DIR / "04_tests_and_audit.sql", **conn)
    elif args.action == "rerun":
        run_psql_file(SQL_DIR / "01_stage_clean_and_load.sql", variables={"load_date": args.load_date or "2026-06-09"}, **conn)
        run_psql_file(SQL_DIR / "04_tests_and_audit.sql", **conn)
    elif args.action == "test":
        run_psql_file(SQL_DIR / "04_tests_and_audit.sql", **conn)
    elif args.action == "analytics":
        run_psql_file(SQL_DIR / "02_governed_metric.sql", **conn)
        run_psql_file(SQL_DIR / "03_business_questions.sql", **conn)
    elif args.action == "tune":
        run_psql_file(SQL_DIR / "05_performance_tuning.sql", **conn)
    elif args.action == "rls":
        run_psql_file(SQL_DIR / "06_rls_security.sql", **conn)

    print(f"\n[OK] Action '{args.action}' completed successfully.")
    return 0


if __name__ == "__main__":
    sys.exit(main())