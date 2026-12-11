"""
load_to_sqlserver.py  —  Phase 2: Ingestion (Source files -> SQL Server EV_Analytics.bronze)

What it does
  1. Reads every source file (CSV, Excel, JSON) from data/source/
  2. Loads it AS-IS into the matching bronze.raw_* table (no cleaning here!)
  3. Adds two audit columns: load_timestamp and source_file_name
  4. Writes one row per file into bronze.load_log (SUCCESS / FAILED)

Two load strategies (same as real projects)
  INCREMENTAL  : load a file only once. Re-running skips files already loaded.
                 Used for monthly sales files and one-time exports.
  FULL_REFRESH : delete the table's rows and reload the whole file every run.
                 Used for master data (products, locations, dealers, targets),
                 because those files are always sent as a complete latest copy.

Run from the project root:   python python/load_to_sqlserver.py
"""

import json
from datetime import datetime
from pathlib import Path
import os

import pandas as pd
from dotenv import load_dotenv
from sqlalchemy import create_engine, text
from sqlalchemy.engine import URL

# ---------------------------------------------------------------- settings --
PROJECT_ROOT = Path(__file__).resolve().parent.parent   # folder above /python
SOURCE_DIR = PROJECT_ROOT / "data" / "source"
load_dotenv(PROJECT_ROOT / ".env")                       # reads server name / login from .env
DATABASE = "EV_Analytics"
SCHEMA = "bronze"

# Each entry = one source system: where its files are, how to read them, where they go.
SOURCES = [
    # system name,          file pattern,                          reader,  JSON key,  target table,            load type
    ("Dealer Mgmt System",  "dms_sales/sales_*.csv",               "csv",   None,      "raw_dms_sales",         "INCREMENTAL"),
    ("Product Master",      "product/product_master.xlsx",         "excel", None,      "raw_product_master",    "FULL_REFRESH"),
    ("Location Master",     "location/location_master.csv",        "csv",   None,      "raw_location_master",   "FULL_REFRESH"),
    ("Finance Portal",      "finance/finance_subsidy.json",        "json",  "records", "raw_finance_subsidy",   "INCREMENTAL"),
    ("Service CRM",         "service/service_crm.csv",             "csv",   None,      "raw_service_crm",       "INCREMENTAL"),
    ("Market Data Feed",    "market/market_indicators.json",       "json",  "data",    "raw_market_indicators", "INCREMENTAL"),
    ("Sales Targets",       "targets/sales_targets.xlsx",          "excel", None,      "raw_sales_targets",     "FULL_REFRESH"),
    ("Dealer Master",       "dealers/dealer_master.csv",           "csv",   None,      "raw_dealer_master",     "FULL_REFRESH"),
]


def get_engine():
    """Connect to SQL Server through an ODBC driver (pyodbc).

    SQL_AUTH=windows -> Windows login (most common on a local laptop, no password)
    SQL_AUTH=sql     -> SQL Server login with SQL_USER / SQL_PASSWORD
    """
    conn_str = (
        f"DRIVER={{{os.getenv('SQL_DRIVER', 'ODBC Driver 17 for SQL Server')}}};"
        f"SERVER={os.getenv('SQL_SERVER', 'localhost')};"
        f"DATABASE={DATABASE};"
        "TrustServerCertificate=yes;"          # local server has no trusted SSL certificate
    )
    if os.getenv("SQL_AUTH", "windows").lower() == "windows":
        conn_str += "Trusted_Connection=yes;"
    else:
        conn_str += f"UID={os.getenv('SQL_USER')};PWD={os.getenv('SQL_PASSWORD')};"

    url = URL.create("mssql+pyodbc", query={"odbc_connect": conn_str})
    # fast_executemany = send rows to SQL Server in big batches (much faster for 39k rows)
    return create_engine(url, fast_executemany=True)


def read_file(path, reader, json_key):
    """Read any source file and return a DataFrame where every value is text (or None)."""
    if reader == "csv":
        df = pd.read_csv(path, dtype=str)
    elif reader == "excel":
        df = pd.read_excel(path, dtype=str)
    else:  # json: the rows sit inside a key, like an API response {"records": [...]}
        with open(path, encoding="utf-8") as f:
            df = pd.DataFrame(json.load(f)[json_key])
        df = df.astype(object).where(df.notna(), None)
        df = df.apply(lambda col: col.map(lambda v: None if v is None else str(v)))
    return df.astype(object).where(df.notna(), None)   # blank cells -> NULL in SQL Server


def already_loaded_files(engine):
    """File names that were loaded successfully before (used to skip them)."""
    with engine.connect() as conn:
        rows = conn.execute(text("SELECT file_name FROM bronze.load_log WHERE load_status = 'SUCCESS'"))
        return {r[0] for r in rows}


def write_log(engine, **entry):
    with engine.begin() as conn:
        conn.execute(text("""
            INSERT INTO bronze.load_log (source_system, file_name, target_table, load_type, rows_in_file,
                                  rows_loaded, load_status, error_message, started_at, finished_at)
            VALUES (:source_system, :file_name, :target_table, :load_type, :rows_in_file,
                    :rows_loaded, :load_status, :error_message, :started_at, :finished_at)"""), entry)


def load_one_file(engine, system, path, reader, json_key, table, load_type):
    started = datetime.now()
    rows_in_file = None
    try:
        df = read_file(path, reader, json_key)
        rows_in_file = len(df)
        df["load_timestamp"] = started
        df["source_file_name"] = path.name

        # engine.begin() = one transaction: if anything fails, nothing is half-loaded.
        with engine.begin() as conn:
            if load_type == "FULL_REFRESH":
                conn.execute(text(f"DELETE FROM {SCHEMA}.{table}"))   # DELETE (not TRUNCATE): simple and rolls back cleanly
            df.to_sql(table, conn, schema=SCHEMA, if_exists="append", index=False, chunksize=5000)

        status, error, loaded = "SUCCESS", None, rows_in_file
    except Exception as e:
        status, error, loaded = "FAILED", str(e)[:1000], 0

    write_log(engine, source_system=system, file_name=path.name, target_table=table,
              load_type=load_type, rows_in_file=rows_in_file, rows_loaded=loaded,
              load_status=status, error_message=error, started_at=started, finished_at=datetime.now())
    print(f"  {status:<7} {path.name:<28} -> {table:<24} {loaded:>6} rows" + (f"  ERROR: {error[:80]}" if error else ""))
    return status


def main():
    engine = get_engine()
    done_before = already_loaded_files(engine)
    summary = {"SUCCESS": 0, "FAILED": 0, "SKIPPED": 0}

    print(f"Ingestion run started {datetime.now():%Y-%m-%d %H:%M:%S}\n")
    for system, pattern, reader, json_key, table, load_type in SOURCES:
        print(f"[{system}]  ({load_type})")
        files = sorted(SOURCE_DIR.glob(pattern))
        if not files:
            print(f"  WARNING: no files found for {pattern}")
        for path in files:
            if load_type == "INCREMENTAL" and path.name in done_before:
                summary["SKIPPED"] += 1          # already in bronze, don't load twice
                continue
            summary[load_one_file(engine, system, path, reader, json_key, table, load_type)] += 1
        print()

    print(f"Done. Loaded: {summary['SUCCESS']}  Failed: {summary['FAILED']}  "
          f"Skipped (already loaded): {summary['SKIPPED']}")


if __name__ == "__main__":
    main()
