USE EV_Analytics;
GO
SET NOCOUNT ON;

IF OBJECT_ID('tempdb..#qc') IS NOT NULL DROP TABLE #qc;
CREATE TABLE #qc (
    check_id    INT IDENTITY(1,1),
    layer       VARCHAR(20),
    check_type  VARCHAR(5),        -- MATCH: expected = actual (and > 0) | ZERO: actual must be 0
    check_name  VARCHAR(100),
    expected    BIGINT,
    actual      BIGINT,
    status AS CASE WHEN expected = actual AND (check_type = 'ZERO' OR expected > 0)
                   THEN 'PASS' ELSE 'FAIL' END
);

/* ===== A. Row counts across layers ===== */
INSERT INTO #qc (layer, check_type, check_name, expected, actual) VALUES ('x','x','x',0,0); -- placeholder, removed below
DELETE FROM #qc;

-- Bronze -> Silver
INSERT INTO #qc (layer, check_type, check_name, expected, actual)
SELECT 'bronze->silver', 'MATCH', 'dms_sales: distinct record_ids = silver rows',
       (SELECT COUNT(DISTINCT record_id) FROM bronze.raw_dms_sales), (SELECT COUNT(*) FROM silver.dms_sales)
UNION ALL SELECT 'bronze->silver', 'MATCH', 'finance_subsidy rows',
       (SELECT COUNT(*) FROM bronze.raw_finance_subsidy), (SELECT COUNT(*) FROM silver.finance_subsidy)
UNION ALL SELECT 'bronze->silver', 'MATCH', 'service_crm rows',
       (SELECT COUNT(*) FROM bronze.raw_service_crm), (SELECT COUNT(*) FROM silver.service_crm)
UNION ALL SELECT 'bronze->silver', 'MATCH', 'location_master rows',
       (SELECT COUNT(*) FROM bronze.raw_location_master), (SELECT COUNT(*) FROM silver.location_master)
UNION ALL SELECT 'bronze->silver', 'MATCH', 'product_master rows',
       (SELECT COUNT(*) FROM bronze.raw_product_master), (SELECT COUNT(*) FROM silver.product_master)
UNION ALL SELECT 'bronze->silver', 'MATCH', 'market_indicators rows',
       (SELECT COUNT(*) FROM bronze.raw_market_indicators), (SELECT COUNT(*) FROM silver.market_indicators)
UNION ALL SELECT 'bronze->silver', 'MATCH', 'sales_targets rows',
       (SELECT COUNT(*) FROM bronze.raw_sales_targets), (SELECT COUNT(*) FROM silver.sales_targets)
UNION ALL SELECT 'bronze->silver', 'MATCH', 'dealer_master rows',
       (SELECT COUNT(*) FROM bronze.raw_dealer_master), (SELECT COUNT(*) FROM silver.dealer_master);

-- Silver -> Gold
INSERT INTO #qc (layer, check_type, check_name, expected, actual)
SELECT 'silver->gold', 'MATCH', 'fact_sales rows = silver sales rows',
       (SELECT COUNT(*) FROM silver.dms_sales), (SELECT COUNT(*) FROM gold.fact_sales)
UNION ALL SELECT 'silver->gold', 'MATCH', 'fact_market rows',
       (SELECT COUNT(*) FROM silver.market_indicators), (SELECT COUNT(*) FROM gold.fact_market)
UNION ALL SELECT 'silver->gold', 'MATCH', 'fact_targets rows',
       (SELECT COUNT(*) FROM silver.sales_targets), (SELECT COUNT(*) FROM gold.fact_targets)
UNION ALL SELECT 'silver->gold', 'MATCH', 'dim_location rows',
       (SELECT COUNT(*) FROM silver.location_master), (SELECT COUNT(*) FROM gold.dim_location)
UNION ALL SELECT 'silver->gold', 'MATCH', 'dim_model rows',
       (SELECT COUNT(*) FROM silver.product_master), (SELECT COUNT(*) FROM gold.dim_model)
UNION ALL SELECT 'silver->gold', 'MATCH', 'fact_dealer_network rows = months x city-player pairs',
       (SELECT COUNT(*) FROM gold.dim_date)
         * (SELECT COUNT(*) FROM (SELECT DISTINCT city, player_code FROM silver.dealer_master) AS p),
       (SELECT COUNT(*) FROM gold.fact_dealer_network)
UNION ALL SELECT 'silver->gold', 'MATCH', 'dealers active in last month = dealer_master rows',
       (SELECT COUNT(*) FROM silver.dealer_master),
       (SELECT SUM(dealers_active) FROM gold.fact_dealer_network
        WHERE date_key = (SELECT MAX(date_key) FROM gold.dim_date));

/* ===== B. Totals must not change between layers ===== */
INSERT INTO #qc (layer, check_type, check_name, expected, actual)
SELECT 'silver->gold', 'MATCH', 'total units sold',
       (SELECT SUM(CAST(units_sold AS BIGINT)) FROM silver.dms_sales),
       (SELECT SUM(CAST(units_sold AS BIGINT)) FROM gold.fact_sales)
UNION ALL SELECT 'silver->gold', 'MATCH', 'total revenue (INR)',
       (SELECT SUM(CAST(units_sold AS BIGINT) * avg_selling_price_inr) FROM silver.dms_sales),
       (SELECT SUM(revenue_inr) FROM gold.fact_sales)
UNION ALL SELECT 'silver->gold', 'MATCH', 'total subsidy (INR)',
       (SELECT SUM(CAST(s.units_sold AS BIGINT) * f.subsidy_per_unit_inr)
        FROM silver.dms_sales AS s JOIN silver.finance_subsidy AS f ON s.record_id = f.record_id),
       (SELECT SUM(total_subsidy_inr) FROM gold.fact_sales)
UNION ALL SELECT 'silver->gold', 'MATCH', 'total target units',
       (SELECT SUM(CAST(target_units AS BIGINT)) FROM silver.sales_targets),
       (SELECT SUM(CAST(target_units AS BIGINT)) FROM gold.fact_targets)
UNION ALL SELECT 'silver->gold', 'MATCH', 'missing-price rows = NULL-revenue rows',
       (SELECT COUNT(*) FROM silver.dms_sales WHERE is_price_missing = 1),
       (SELECT COUNT(*) FROM gold.fact_sales WHERE revenue_inr IS NULL)
UNION ALL SELECT 'silver->gold', 'MATCH', 'invalid CSAT rows flagged',
       (SELECT COUNT(*) FROM silver.service_crm WHERE is_csat_invalid = 1),
       (SELECT COUNT(*) FROM gold.fact_sales WHERE is_csat_invalid = 1);

/* ===== C. Integrity: each of these must be zero ===== */
INSERT INTO #qc (layer, check_type, check_name, expected, actual)
SELECT 'gold', 'ZERO', 'duplicate record_ids in fact_sales', 0,
       (SELECT COUNT(*) - COUNT(DISTINCT record_id) FROM gold.fact_sales)
UNION ALL SELECT 'gold', 'ZERO', 'sales with no market row (city -> state -> month)', 0,
       (SELECT COUNT(*)
        FROM gold.fact_sales AS f
        JOIN gold.dim_location AS l ON f.city_key = l.city_key
        LEFT JOIN gold.fact_market AS m ON m.date_key = f.date_key AND m.state_key = l.state_key
        WHERE m.state_key IS NULL)
UNION ALL SELECT 'gold', 'ZERO', 'sales with no active dealer (city + player + month)', 0,
       (SELECT COUNT(*)
        FROM (SELECT DISTINCT f.date_key, f.city_key, m.player_key
              FROM gold.fact_sales AS f JOIN gold.dim_model AS m ON f.model_key = m.model_key) AS x
        LEFT JOIN gold.fact_dealer_network AS n
               ON n.date_key = x.date_key AND n.city_key = x.city_key AND n.player_key = x.player_key
        WHERE n.dealers_active IS NULL OR n.dealers_active = 0)
UNION ALL SELECT 'bronze', 'ZERO', 'source files that failed to load and never succeeded', 0,
       (SELECT COUNT(DISTINCT f.file_name)
        FROM bronze.load_log AS f
        WHERE f.load_status = 'FAILED'
          AND NOT EXISTS (SELECT 1 FROM bronze.load_log AS s
                          WHERE s.file_name = f.file_name AND s.load_status = 'SUCCESS'));

/* ===== Report ===== */
SELECT check_id, layer, check_type, check_name, expected, actual, status
FROM #qc
ORDER BY check_id;

SELECT status, COUNT(*) AS checks FROM #qc GROUP BY status;