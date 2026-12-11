/* =====================================================================
   02_bronze_tables.sql   (SQL Server / T-SQL)
   Purpose : Create the raw (bronze) tables that Python loads into,
             plus the load_log audit table.
   Run     : Once, after 01_create_database.sql. Safe to re-run
             (it drops and recreates every table, so all bronze data is cleared).

   Bronze rules
   1. Every source column is VARCHAR (text). Sources contain messy values
      like "17,500" or "01-03-2024". With INT/DATE columns those rows would
      FAIL to load. Bronze accepts everything; Silver fixes the types.
   2. Column names match the source files exactly.
   3. Two audit columns on every table: when the row was loaded, from which file.
   ===================================================================== */

USE EV_Analytics;
GO

/* ---------- Audit table: one row per file per load attempt ---------- */
DROP TABLE IF EXISTS bronze.load_log;
CREATE TABLE bronze.load_log (
    load_id          INT IDENTITY(1,1) PRIMARY KEY,   -- IDENTITY = auto-number
    source_system    VARCHAR(50),
    file_name        VARCHAR(255),
    target_table     VARCHAR(100),
    load_type        VARCHAR(20),     -- INCREMENTAL or FULL_REFRESH
    rows_in_file     INT,
    rows_loaded      INT,
    load_status      VARCHAR(20),     -- SUCCESS or FAILED
    error_message    VARCHAR(MAX),
    started_at       DATETIME2,
    finished_at      DATETIME2
);

/* ---------- 1. Dealer Management System (36 monthly CSVs) ---------- */
DROP TABLE IF EXISTS bronze.raw_dms_sales;
CREATE TABLE bronze.raw_dms_sales (
    record_id                VARCHAR(50),
    month_date               VARCHAR(50),
    city                     VARCHAR(100),
    model_code               VARCHAR(50),
    sales_channel            VARCHAR(50),
    use_type                 VARCHAR(50),
    test_rides               VARCHAR(50),
    bookings                 VARCHAR(50),
    units_sold               VARCHAR(50),
    new_registrations        VARCHAR(50),
    avg_selling_price_inr    VARCHAR(50),
    dominant_age_group       VARCHAR(50),
    first_time_ev_buyer_pct  VARCHAR(50),
    load_timestamp           DATETIME2,
    source_file_name         VARCHAR(255)
);

/* ---------- 2. Product Master (Excel) ---------- */
DROP TABLE IF EXISTS bronze.raw_product_master;
CREATE TABLE bronze.raw_product_master (
    model_code               VARCHAR(50),
    player_code              VARCHAR(50),
    vehicle_segment          VARCHAR(50),
    price_band               VARCHAR(50),
    battery_capacity_kwh     VARCHAR(50),
    battery_type             VARCHAR(50),
    motor_power_kw           VARCHAR(50),
    range_km                 VARCHAR(50),
    top_speed_kmph           VARCHAR(50),
    charging_time_hrs        VARCHAR(50),
    swappable_battery_flag   VARCHAR(50),
    launch_date              VARCHAR(50),
    load_timestamp           DATETIME2,
    source_file_name         VARCHAR(255)
);

/* ---------- 3. Location Master (CSV) ---------- */
DROP TABLE IF EXISTS bronze.raw_location_master;
CREATE TABLE bronze.raw_location_master (
    city_id                  VARCHAR(50),
    city                     VARCHAR(100),
    state                    VARCHAR(100),
    region                   VARCHAR(50),
    city_tier                VARCHAR(50),
    market_type              VARCHAR(50),
    load_timestamp           DATETIME2,
    source_file_name         VARCHAR(255)
);

/* ---------- 4. Finance & Subsidy Portal (JSON) ---------- */
DROP TABLE IF EXISTS bronze.raw_finance_subsidy;
CREATE TABLE bronze.raw_finance_subsidy (
    record_id                   VARCHAR(50),
    subsidy_scheme              VARCHAR(100),
    subsidy_per_unit_inr        VARCHAR(50),
    finance_penetration_pct     VARCHAR(50),
    avg_loan_interest_rate_pct  VARCHAR(50),
    avg_down_payment_inr        VARCHAR(50),
    load_timestamp              DATETIME2,
    source_file_name            VARCHAR(255)
);

/* ---------- 5. Service CRM (CSV) ---------- */
DROP TABLE IF EXISTS bronze.raw_service_crm;
CREATE TABLE bronze.raw_service_crm (
    record_id                    VARCHAR(50),
    service_tickets              VARCHAR(50),
    warranty_claims              VARCHAR(50),
    avg_service_cost_inr         VARCHAR(50),
    csat_score                   VARCHAR(50),
    avg_running_cost_inr_per_km  VARCHAR(50),
    load_timestamp               DATETIME2,
    source_file_name             VARCHAR(255)
);

/* ---------- 6. Market Data Feed (JSON) ---------- */
DROP TABLE IF EXISTS bronze.raw_market_indicators;
CREATE TABLE bronze.raw_market_indicators (
    month_date                    VARCHAR(50),
    state                         VARCHAR(100),
    petrol_price_per_litre        VARCHAR(50),
    charging_stations_count       VARCHAR(50),
    avg_battery_cost_per_kwh_inr  VARCHAR(50),
    ice_two_wheeler_sales         VARCHAR(50),
    ev_penetration_pct            VARCHAR(50),
    load_timestamp                DATETIME2,
    source_file_name              VARCHAR(255)
);

/* ---------- 7. Sales Targets (Excel) ---------- */
DROP TABLE IF EXISTS bronze.raw_sales_targets;
CREATE TABLE bronze.raw_sales_targets (
    fiscal_year              VARCHAR(50),
    month_date               VARCHAR(50),
    region                   VARCHAR(50),
    vehicle_segment          VARCHAR(50),
    target_units             VARCHAR(50),
    load_timestamp           DATETIME2,
    source_file_name         VARCHAR(255)
);

/* ---------- 8. Dealer Master (CSV) ---------- */
DROP TABLE IF EXISTS bronze.raw_dealer_master;
CREATE TABLE bronze.raw_dealer_master (
    dealer_id                VARCHAR(50),
    city                     VARCHAR(100),
    player_code              VARCHAR(50),
    dealer_type              VARCHAR(50),
    opening_date             VARCHAR(50),
    status                   VARCHAR(50),
    load_timestamp           DATETIME2,
    source_file_name         VARCHAR(255)
);
GO

-- Check: should list 9 tables in the bronze schema
SELECT TABLE_SCHEMA, TABLE_NAME
FROM INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'bronze'
ORDER BY TABLE_NAME;
