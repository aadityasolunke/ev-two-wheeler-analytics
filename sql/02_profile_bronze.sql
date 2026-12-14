USE EV_Analytics;
/* FINDINGS LOG
   1. dms_sales: 75 duplicate record_ids, all in files 2024_08, 2025_12, 2026_05 (25 each)
*/
--Check 1 : Duplicates in dms_sales
SELECT COUNT(*)  AS Total_rows,
	COUNT(DISTINCT record_id) AS Distinct_ids
FROM bronze.raw_dms_sales;

--Check 2: which ID appear more than once
SELECT record_id, COUNT(*) AS times_found
FROM bronze.raw_dms_sales
GROUP BY record_id 
HAVING COUNT(*) > 1 
ORDER BY times_found DESC;


--Check 3: which files do the duplicates come from 
SELECT source_file_name,
	COUNT(*) - COUNT(DISTINCT record_id) AS extra_rows
FROM bronze.raw_dms_sales
GROUP BY source_file_name
HAVING COUNT(*) > COUNT(DISTINCT record_id);


-- Check 4: are duplicate rows exact copies?
SELECT COUNT(*) AS distinct_full_rows
FROM (
    SELECT DISTINCT record_id, month_date, city, model_code, sales_channel, use_type,
           test_rides, bookings, units_sold, new_registrations,
           avg_selling_price_inr, dominant_age_group, first_time_ev_buyer_pct
    FROM bronze.raw_dms_sales
) AS t;


/*  2. dms_sales duplicates are EXACT copies -> Silver: keep one row per record_id  */
/*  3. city: 29 cities in up to 5 variants (case, leading/trailing spaces) ~1,170 rows -> Silver: match to location master
    4. sales_channel: 40 rows lowercase -> Silver: standardise capitalisation
    5. month_date: DD-MM-YYYY in 2024_03 and 2025_07 files (2,037 rows) -> Silver: TRY_CONVERT style 105 vs 23
    6. avg_selling_price_inr: 60 NULLs -> Silver: decision pending                         */




--Check 2a: city spelling variants (case-sensitive + length ) 
SELECT city COLLATE Latin1_General_CS_AS AS city_exact,
    DATALENGTH(city)   AS bytes,
    COUNT(*)  AS n 
FROM bronze.raw_dms_sales
GROUP BY city COLLATE Latin1_General_CS_AS, DATALENGTH(city)
ORDER BY city_exact ;


--Check 2b: sales_channel variants 
SELECT sales_channel COLLATE Latin1_General_CS_AS AS channel_exact,
       COUNT(*) AS n
FROM bronze.raw_dms_sales
GROUP BY sales_channel COLLATE Latin1_General_CS_AS
ORDER BY channel_exact;

-- Check 3: rows where month_date is NOT in YYYY-MM-DD format
SELECT source_file_name, COUNT(*) AS rows_with_other_format, MIN(month_date) AS example
FROM bronze.raw_dms_sales
WHERE month_date NOT LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'
GROUP BY source_file_name;

-- Check 4: blanks in key numeric columns
SELECT
    SUM(CASE WHEN avg_selling_price_inr IS NULL THEN 1 ELSE 0 END) AS null_price,
    SUM(CASE WHEN units_sold            IS NULL THEN 1 ELSE 0 END) AS null_units,
    SUM(CASE WHEN city                  IS NULL THEN 1 ELSE 0 END) AS null_city,
    SUM(CASE WHEN model_code            IS NULL THEN 1 ELSE 0 END) AS null_model
FROM bronze.raw_dms_sales;



-- Check 5a: values that can't convert to numbers
SELECT
  SUM(CASE WHEN test_rides IS NOT NULL AND TRY_CAST(test_rides AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_test_rides,
  SUM(CASE WHEN bookings IS NOT NULL AND TRY_CAST(bookings AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_bookings,
  SUM(CASE WHEN units_sold IS NOT NULL AND TRY_CAST(units_sold AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_units,
  SUM(CASE WHEN new_registrations IS NOT NULL AND TRY_CAST(new_registrations AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_regs,
  SUM(CASE WHEN avg_selling_price_inr IS NOT NULL AND TRY_CAST(avg_selling_price_inr AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_price,
  SUM(CASE WHEN first_time_ev_buyer_pct IS NOT NULL AND TRY_CAST(first_time_ev_buyer_pct AS DECIMAL(5,2)) IS NULL THEN 1 ELSE 0 END) AS bad_pct
FROM bronze.raw_dms_sales;

-- Check 5b: ranges (min / max)
SELECT MIN(TRY_CAST(units_sold AS INT)) AS min_units, MAX(TRY_CAST(units_sold AS INT)) AS max_units,
       MIN(TRY_CAST(avg_selling_price_inr AS INT)) AS min_price, MAX(TRY_CAST(avg_selling_price_inr AS INT)) AS max_price,
       MIN(TRY_CAST(first_time_ev_buyer_pct AS DECIMAL(5,2))) AS min_pct, MAX(TRY_CAST(first_time_ev_buyer_pct AS DECIMAL(5,2))) AS max_pct
FROM bronze.raw_dms_sales;

-- Check 5c: business-rule violations (each should return 0)
SELECT
  SUM(CASE WHEN TRY_CAST(units_sold AS INT) > TRY_CAST(bookings AS INT) THEN 1 ELSE 0 END) AS units_more_than_bookings,
  SUM(CASE WHEN TRY_CAST(new_registrations AS INT) > TRY_CAST(units_sold AS INT) THEN 1 ELSE 0 END) AS regs_more_than_units
FROM bronze.raw_dms_sales;




--======================LOCATION MASTER===============--
--is each city listed once 
SELECT COUNT(*)                  AS total_rows,
       COUNT(DISTINCT city_id)   AS distinct_city_ids,
       COUNT(DISTINCT city)      AS distinct_cities
FROM bronze.raw_location_master;


--messy text in the descriptive columns 
SELECT 'state' AS col, state COLLATE Latin1_General_CS_AS AS val, DATALENGTH(state) AS bytes, COUNT(*) AS n
FROM bronze.raw_location_master
GROUP BY state COLLATE Latin1_General_CS_AS, DATALENGTH(state)
UNION ALL
SELECT 'region', region COLLATE Latin1_General_CS_AS, DATALENGTH(region), COUNT(*)
FROM bronze.raw_location_master
GROUP BY region COLLATE Latin1_General_CS_AS, DATALENGTH(region)
UNION ALL
SELECT 'city_tier', city_tier COLLATE Latin1_General_CS_AS, DATALENGTH(city_tier), COUNT(*)
FROM bronze.raw_location_master
GROUP BY city_tier COLLATE Latin1_General_CS_AS, DATALENGTH(city_tier)
UNION ALL
SELECT 'market_type', market_type COLLATE Latin1_General_CS_AS, DATALENGTH(market_type), COUNT(*)
FROM bronze.raw_location_master
GROUP BY market_type COLLATE Latin1_General_CS_AS, DATALENGTH(market_type)
ORDER BY col, val;

--blanks 
SELECT SUM(CASE WHEN city_id  IS NULL THEN 1 ELSE 0 END) AS null_city_id,
       SUM(CASE WHEN state IS NULL THEN 1 ELSE 0 END) AS null_state,
       SUM(CASE WHEN region      IS NULL THEN 1 ELSE 0 END) AS null_region,
       SUM(CASE WHEN city_tier IS NULL THEN 1 ELSE 0 END) AS null_tier,
       SUM(CASE WHEN market_type IS NULL THEN 1 ELSE 0 END) AS null_market
FROM bronze.raw_location_master;





-- ===== PRODUCT MASTER =====
--is each model listed once 
SELECT COUNT(*) AS total_rows,
    COUNT(DISTINCT model_code) AS distinct_models
FROM bronze.raw_product_master;

--text variants in the descriptive columns

SELECT 'player_code' AS col, player_code COLLATE Latin1_General_CS_AS AS val, DATALENGTH(player_code) AS bytes,COUNT(*) AS n
FROM bronze.raw_product_master
GROUP BY player_code COLLATE Latin1_General_CS_AS, DATALENGTH(player_code)
UNION ALL
SELECT 'vehicle_segment', vehicle_segment COLLATE Latin1_General_CS_AS, DATALENGTH(vehicle_segment), COUNT(*)
FROM bronze.raw_product_master
GROUP BY vehicle_segment COLLATE Latin1_General_CS_AS, DATALENGTH(vehicle_segment)
UNION ALL
SELECT 'price_band', price_band COLLATE Latin1_General_CS_AS, DATALENGTH(price_band), COUNT(*)
FROM bronze.raw_product_master
GROUP BY price_band COLLATE Latin1_General_CS_AS, DATALENGTH(price_band)
UNION ALL
SELECT 'battery_type', battery_type COLLATE Latin1_General_CS_AS, DATALENGTH(battery_type), COUNT(*)
FROM bronze.raw_product_master
GROUP BY battery_type COLLATE Latin1_General_CS_AS, DATALENGTH(battery_type)
UNION ALL
SELECT 'swappable_flag', swappable_battery_flag COLLATE Latin1_General_CS_AS, DATALENGTH(swappable_battery_flag), COUNT(*)
FROM bronze.raw_product_master
GROUP BY swappable_battery_flag COLLATE Latin1_General_CS_AS, DATALENGTH(swappable_battery_flag)
ORDER BY col, val;

--how do the launch dates actually look? 
SELECT TOP 5 model_code, launch_date, LEN(launch_date) AS length_of_text
FROM bronze.raw_product_master;

---rows fail a clean YYYY-MM-DD pattern: 
SELECT COUNT(*) AS not_plain_date
FROM bronze.raw_product_master
WHERE launch_date NOT LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]';


--numeric columns
SELECT
  SUM(CASE WHEN TRY_CAST(battery_capacity_kwh AS DECIMAL(6,2)) IS NULL THEN 1 ELSE 0 END) AS bad_battery,
  SUM(CASE WHEN TRY_CAST(motor_power_kw       AS DECIMAL(6,2)) IS NULL THEN 1 ELSE 0 END) AS bad_motor,
  SUM(CASE WHEN TRY_CAST(range_km             AS INT)          IS NULL THEN 1 ELSE 0 END) AS bad_range,
  SUM(CASE WHEN TRY_CAST(top_speed_kmph       AS INT)          IS NULL THEN 1 ELSE 0 END) AS bad_speed,
  SUM(CASE WHEN TRY_CAST(charging_time_hrs    AS DECIMAL(6,2)) IS NULL THEN 1 ELSE 0 END) AS bad_charge,
  MIN(TRY_CAST(battery_capacity_kwh AS DECIMAL(6,2))) AS min_battery, MAX(TRY_CAST(battery_capacity_kwh AS DECIMAL(6,2))) AS max_battery,
  MIN(TRY_CAST(range_km AS INT)) AS min_range,         MAX(TRY_CAST(range_km AS INT)) AS max_range,
  MIN(TRY_CAST(top_speed_kmph AS INT)) AS min_speed,   MAX(TRY_CAST(top_speed_kmph AS INT)) AS max_speed
FROM bronze.raw_product_master;




-- ===== FINANCE SUBSIDY =====

--Duplicates 
SELECT COUNT(*) AS Total_rows, 
    COUNT(DISTINCT record_id) AS distinct_ids FROM bronze.raw_finance_subsidy;


--Finance Records with no matching sale 
SELECT COUNT(*) AS finance_without_sale
FROM bronze.raw_finance_subsidy AS f
LEFT JOIN silver.dms_sales AS s ON f.record_id = s.record_id
WHERE s.record_id IS NULL;

--Sales with no finance record
SELECT COUNT(*) AS sale_without_finance
FROM silver.dms_sales AS s 
LEFT JOIN bronze.raw_finance_subsidy AS f ON s.record_id = f.record_id
WHERE f.record_id IS NULL;


--Scheme names
SELECT subsidy_scheme COLLATE Latin1_General_CS_AS AS scheme_exact, 
        DATALENGTH(subsidy_scheme) AS bytes,
        COUNT(*) AS n
FROM bronze.raw_finance_subsidy
GROUP BY subsidy_scheme COLLATE Latin1_General_CS_AS, DATALENGTH(subsidy_scheme)
ORDER BY scheme_exact;


--values that won't convert to numbers
SELECT
  SUM(CASE WHEN subsidy_per_unit_inr       IS NOT NULL AND TRY_CAST(subsidy_per_unit_inr       AS INT)          IS NULL THEN 1 ELSE 0 END) AS bad_subsidy,
  SUM(CASE WHEN finance_penetration_pct    IS NOT NULL AND TRY_CAST(finance_penetration_pct    AS DECIMAL(6,2)) IS NULL THEN 1 ELSE 0 END) AS bad_fin_pct,
  SUM(CASE WHEN avg_loan_interest_rate_pct IS NOT NULL AND TRY_CAST(avg_loan_interest_rate_pct AS DECIMAL(6,2)) IS NULL THEN 1 ELSE 0 END) AS bad_loan_rate,
  SUM(CASE WHEN avg_down_payment_inr       IS NOT NULL AND TRY_CAST(avg_down_payment_inr       AS INT)          IS NULL THEN 1 ELSE 0 END) AS bad_down_payment
FROM bronze.raw_finance_subsidy;



--if any col shows number above 0, look at the actual values 
SELECT TOP 10 record_id , subsidy_per_unit_inr 
FROM bronze.raw_finance_subsidy
WHERE subsidy_per_unit_inr IS  NOT NULL AND TRY_CAST(subsidy_per_unit_inr AS INT) IS NULL;

--blanks and ranges
SELECT
  SUM(CASE WHEN subsidy_scheme            IS NULL THEN 1 ELSE 0 END) AS null_scheme,
  SUM(CASE WHEN subsidy_per_unit_inr      IS NULL THEN 1 ELSE 0 END) AS null_subsidy,
  SUM(CASE WHEN finance_penetration_pct   IS NULL THEN 1 ELSE 0 END) AS null_fin_pct,
  SUM(CASE WHEN avg_loan_interest_rate_pct IS NULL THEN 1 ELSE 0 END) AS null_loan_rate,
  SUM(CASE WHEN avg_down_payment_inr      IS NULL THEN 1 ELSE 0 END) AS null_down_payment,
  MIN(TRY_CAST(finance_penetration_pct AS DECIMAL(6,2)))    AS min_fin_pct,  MAX(TRY_CAST(finance_penetration_pct AS DECIMAL(6,2)))    AS max_fin_pct,
  MIN(TRY_CAST(avg_loan_interest_rate_pct AS DECIMAL(6,2))) AS min_rate,     MAX(TRY_CAST(avg_loan_interest_rate_pct AS DECIMAL(6,2))) AS max_rate
FROM bronze.raw_finance_subsidy;


SELECT
  SUM(CASE WHEN subsidy_scheme  = 'No Subsidy'
            AND REPLACE(subsidy_per_unit_inr, ',', '') <> '0' THEN 1 ELSE 0 END) AS no_subsidy_but_amount,
  SUM(CASE WHEN subsidy_scheme <> 'No Subsidy'
            AND REPLACE(subsidy_per_unit_inr, ',', '') = '0'  THEN 1 ELSE 0 END) AS scheme_but_zero_amount
FROM bronze.raw_finance_subsidy;


