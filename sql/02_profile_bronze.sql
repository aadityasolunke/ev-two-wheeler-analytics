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


-- ===== SERVICE CRM =====

SELECT COUNT(*) AS total_rows, COUNT(DISTINCT record_id) AS distinct_ids
FROM bronze.raw_service_crm;

--Service records with no matching sale(expect 0) 
SELECT COUNT(*) AS service_without_sale
FROM bronze.raw_service_crm AS c 
LEFT JOIN silver.dms_sales AS s on c.record_id = s.record_id 
WHERE s.record_id IS NULL;


--Sales with no service record (expect 0) 
SELECT COUNT(*) AS sale_without_service 
FROM silver.dms_sales AS s 
LEFT JOIN bronze.raw_service_crm AS c ON s.record_id = c.record_id 
WHERE c.record_id IS NULL;


--can values can be converted to number 
SELECT 
    SUM(CASE WHEN TRY_CAST(service_tickets AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_tickets,
    SUM(CASE WHEN TRY_CAST(warranty_claims AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_claims,
    SUM(CASE WHEN TRY_CAST(avg_service_cost_inr AS DECIMAL(10,2)) IS NULL THEN 1 ELSE 0 END) AS bad_cost,
    SUM(CASE WHEN TRY_CAST(csat_score AS DECIMAL(4,2)) IS NULL THEN 1 ELSE 0 END) AS bad_csat,
    SUM(CASE WHEN TRY_CAST(avg_running_cost_inr_per_km AS DECIMAL(6,3)) IS NULL THEN 1 ELSE 0 END) AS bad_running_cost
    FROM bronze.raw_service_crm;

--RANGES 
SELECT 
    MIN(TRY_CAST(service_tickets AS INT))  AS min_tickets, MAX(TRY_CAST(service_tickets AS INT))  AS max_tickets,
    MIN(TRY_CAST(warranty_claims AS INT)) AS min_claims, MAX(TRY_CAST(warranty_claims AS INT)) AS max_claims,
    MIN(TRY_CAST(avg_service_cost_inr AS DECIMAL(10,2))) AS min_cost, MAX(TRY_CAST(avg_service_cost_inr AS DECIMAL(10,2))) AS max_cost,
    MIN(TRY_CAST(csat_score AS DECIMAL(4,2))) AS min_csat, MAX(TRY_CAST(csat_score AS DECIMAL(4,2))) AS max_csat,
    MIN(TRY_CAST(avg_running_cost_inr_per_km AS DECIMAL (6,3))) AS min_run, MAX(TRY_CAST(avg_running_cost_inr_per_km AS DECIMAL(6,3))) AS max_run
    FROM bronze.raw_service_crm;

--LOGIC RULES 
--A customer can't make more warranty claims than service visits.
SELECT COUNT(*) AS claims_exceed_tickets
FROM bronze.raw_service_crm
WHERE TRY_CAST(warranty_claims AS INT) > TRY_CAST(service_tickets AS INT);


--invalid values exist, and how many rows each? 
SELECT csat_score, COUNT(*) AS n 
FROM bronze.raw_service_crm 
WHERE TRY_CAST(csat_score AS DECIMAL(4,2)) NOT BETWEEN 1 AND 5 
GROUP BY csat_score
ORDER BY csat_score;

--TOTAL INVALID ROWS AND WHAT SHARE OF ALL ROWS THAT IS 
SELECT COUNT(*) AS invalid_rows,
    CAST(COUNT(*) * 100.0 / (SELECT COUNT(*) FROM bronze.raw_service_crm) AS DECIMAL(6,3)) AS pct_of_rows
FROM bronze.raw_service_crm
WHERE TRY_CAST(csat_score AS DECIMAL(4,2)) NOT BETWEEN 1 AND 5 ;



-- ===== MARKET INDICATORS =====
--this table's grain is month × state, so test that

--Is each month+state combination unique? 
SELECT COUNT(*) AS Total_rows,
    COUNT(DISTINCT CONCAT(month_date, '|',state)) AS distinct_month_state
FROM bronze.raw_market_indicators;

--completeness. Is every state present for every month?
--how many months does each state have, and how many states are there overall? 

SELECT COUNT(DISTINCT state) AS states,
    COUNT(DISTINCT month_date) AS months
FROM bronze.raw_market_indicators;

--states that don't have all months 
SELECT state, COUNT(*) AS months_present
FROM bronze.raw_market_indicators
GROUP BY state
HAVING COUNT(*) <> 36;

--Market states not found in location master
SELECT DISTINCT m.state AS market_state
FROM bronze.raw_market_indicators AS m 
LEFT JOIN silver.location_master AS l ON LTRIM(RTRIM(m.state)) = l.state
WHERE l.state IS NULL;

--location master states with no market data 
SELECT DISTINCT l.state AS master_state
FROM silver.location_master AS l 
LEFT JOIN bronze.raw_market_indicators AS m ON l.state = LTRIM(RTRIM(m.state))
WHERE m.state IS NULL;


-- Date format check (expect 0)
SELECT COUNT(*) AS not_plain_date
FROM bronze.raw_market_indicators
WHERE month_date NOT LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]';

-- Conversions, nulls and ranges
SELECT
  SUM(CASE WHEN TRY_CAST(petrol_price_per_litre       AS DECIMAL(7,2)) IS NULL THEN 1 ELSE 0 END) AS bad_petrol,
  SUM(CASE WHEN TRY_CAST(charging_stations_count      AS INT)          IS NULL THEN 1 ELSE 0 END) AS bad_stations,
  SUM(CASE WHEN TRY_CAST(avg_battery_cost_per_kwh_inr AS INT)          IS NULL THEN 1 ELSE 0 END) AS bad_battery_cost,
  SUM(CASE WHEN TRY_CAST(ice_two_wheeler_sales        AS INT)          IS NULL THEN 1 ELSE 0 END) AS bad_ice_sales,
  SUM(CASE WHEN TRY_CAST(ev_penetration_pct           AS DECIMAL(5,2)) IS NULL THEN 1 ELSE 0 END) AS bad_ev_pct,
  MIN(TRY_CAST(petrol_price_per_litre AS DECIMAL(7,2)))  AS min_petrol, MAX(TRY_CAST(petrol_price_per_litre AS DECIMAL(7,2)))  AS max_petrol,
  MIN(TRY_CAST(ev_penetration_pct AS DECIMAL(5,2)))      AS min_ev_pct, MAX(TRY_CAST(ev_penetration_pct AS DECIMAL(5,2)))      AS max_ev_pct,
  MIN(TRY_CAST(charging_stations_count AS INT))          AS min_stations, MAX(TRY_CAST(charging_stations_count AS INT))        AS max_stations
FROM bronze.raw_market_indicators;



--expect  612 
SELECT COUNT(*) AS rows_in_silver FROM silver.market_indicators;

--Expect 36 months, 2023-11-01 to 2026-10-01 and 17 states 
SELECT COUNT(DISTINCT month_date ) AS months, MIN(month_date) AS first_month,
    MAX(month_date) AS last_month, COUNT(DISTINCT state) AS states
FROM silver.market_indicators;

--The key relationship: every sale should find its market row via city -> state.
--Expect 0
SELECT COUNT(*) AS sales_without_market_row
FROM silver.dms_sales AS s
JOIN silver.location_master AS l ON s.city = l.city
LEFT JOIN silver.market_indicators AS m 
    ON m.month_date = s.month_date AND m.state = l.state
WHERE m.state IS NULL;


-- ===== SALES TARGETS =====
SELECT COUNT(*) AS total_rows,
    COUNT(DISTINCT CONCAT(month_date, '|', region , '|' , vehicle_segment)) AS distinct_keys
FROM bronze.raw_sales_targets;

-- Spellings in the descriptive columns (case-sensitive + byte length)
SELECT 'fiscal_year' AS col, fiscal_year COLLATE Latin1_General_CS_AS AS val, DATALENGTH(fiscal_year) AS bytes, COUNT(*) AS n
FROM bronze.raw_sales_targets GROUP BY fiscal_year COLLATE Latin1_General_CS_AS, DATALENGTH(fiscal_year)
UNION ALL
SELECT 'region', region COLLATE Latin1_General_CS_AS, DATALENGTH(region), COUNT(*)
FROM bronze.raw_sales_targets GROUP BY region COLLATE Latin1_General_CS_AS, DATALENGTH(region)
UNION ALL
SELECT 'vehicle_segment', vehicle_segment COLLATE Latin1_General_CS_AS, DATALENGTH(vehicle_segment), COUNT(*)
FROM bronze.raw_sales_targets GROUP BY vehicle_segment COLLATE Latin1_General_CS_AS, DATALENGTH(vehicle_segment)
ORDER BY col, val;

--Formats , conversions and ranges 
SELECT
    SUM(CASE WHEN month_date NOT LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' THEN 1 ELSE 0 END) AS bad_date_format,
    SUM(CASE WHEN TRY_CAST(target_units AS INT) IS NULL THEN 1 ELSE 0 END) AS bad_target,
    MIN(TRY_CAST(target_units AS INT)) AS min_target,
    MAX(TRY_CAST(target_units AS INT)) AS max_target,
    COUNT(DISTINCT month_date ) AS months
    FROM bronze.raw_sales_targets;

--is the fiscal year consistent with the month ? 
--Each month  should map to exactly ONE fiscal year label 
SELECT month_date, COUNT(DISTINCT fiscal_year) AS labels, MIN(fiscal_year) AS fiscal_year
FROM bronze.raw_sales_targets
GROUP BY month_date
HAVING COUNT(DISTINCT fiscal_year) > 1; 

--Cross-check against a rule: months Apr-Mar 
SELECT COUNT(*) AS wrong_fy 
FROM bronze.raw_sales_targets
WHERE fiscal_year <> 
    'FY' + CAST(CASE WHEN MONTH(TRY_CONVERT(DATE, month_date, 23)) >= 4
                THEN YEAR(TRY_CONVERT(DATE,month_date,23))
                ELSE YEAR(TRY_CONVERT(DATE, month_date, 23)) - 1 END AS VARCHAR(4))
    +'-'+ 
        RIGHT(CAST(CASE WHEN MONTH(TRY_CONVERT(DATE, month_date, 23)) >= 4
                           THEN YEAR(TRY_CONVERT(DATE, month_date, 23)) + 1
                           ELSE YEAR(TRY_CONVERT(DATE, month_date, 23)) END AS VARCHAR(4)), 2);


--Actual sales combination (month X region X segment) that have NO target
SELECT COUNT(*) AS actuals_without_target
FROM(
    SELECT s.month_date, l.region, p.vehicle_segment
    FROM silver.dms_sales AS s 
    JOIN silver.location_master AS l ON s.city = l.city
    JOIN silver.product_master AS p ON s.model_code = p.model_code 
    GROUP BY s.month_date, l.region, p.vehicle_segment
) AS a 
LEFT JOIN bronze.raw_sales_targets AS t 
    ON TRY_CONVERT(DATE, t.month_date,23) =a.month_date
    AND t.region = a.region AND t.vehicle_segment = a.vehicle_segment
WHERE t.region IS NULL;


--Targets that have NO actual sales. 
SELECT COUNT(*) AS targets_without_actuals
FROM bronze.raw_sales_targets AS t 
LEFT JOIN (
    SELECT s.month_date, l.region, p.vehicle_segment
    FROM silver.dms_sales AS s 
    JOIN silver.location_master AS l ON s.city = l.city
    JOIN silver.product_master AS p ON s.model_code = p.model_code
    GROUP BY s.month_date, l.region, p.vehicle_segment 
) AS a ON TRY_CONVERT (DATE, t.month_date, 23) = a.month_date
    AND t.region = a.region AND t.vehicle_segment = a.vehicle_segment
WHERE a.region IS NULL;


-- ===== DEALER MASTER =====
--KEYS
SELECT COUNT(*) AS total_rows, COUNT(DISTINCT dealer_id) AS distinct_dealers 
FROM bronze.raw_dealer_master;


--text variants 
SELECT 'city' AS col, city COLLATE Latin1_General_CS_AS AS val, DATALENGTH(city) AS bytes, COUNT(*) AS n
FROM bronze.raw_dealer_master GROUP BY city COLLATE Latin1_General_CS_AS, DATALENGTH(city)
UNION ALL
SELECT 'player_code', player_code COLLATE Latin1_General_CS_AS, DATALENGTH(player_code), COUNT(*)
FROM bronze.raw_dealer_master GROUP BY player_code COLLATE Latin1_General_CS_AS, DATALENGTH(player_code)
UNION ALL
SELECT 'dealer_type', dealer_type COLLATE Latin1_General_CS_AS, DATALENGTH(dealer_type), COUNT(*)
FROM bronze.raw_dealer_master GROUP BY dealer_type COLLATE Latin1_General_CS_AS, DATALENGTH(dealer_type)
UNION ALL
SELECT 'status', status COLLATE Latin1_General_CS_AS, DATALENGTH(status), COUNT(*)
FROM bronze.raw_dealer_master GROUP BY status COLLATE Latin1_General_CS_AS, DATALENGTH(status)
ORDER BY col, val;

--opening date format, conversion, range 
SELECT SUM(CASE WHEN opening_date NOT LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' THEN 1 ELSE 0 END) AS bad_format,
SUM(CASE WHEN TRY_CONVERT(DATE, opening_date, 23) IS NULL THEN 1 ELSE 0 END) AS bad_date,
MIN(TRY_CONVERT(DATE, opening_date, 23)) AS first_opening,
MAX(TRY_CONVERT(DATE, opening_date,23)) AS last_opening
FROM bronze.raw_dealer_master;

--Dealer cities not in the location master 
SELECT DISTINCT d.city
FROM bronze.raw_dealer_master AS d 
LEFT JOIN silver.location_master AS l ON UPPER(LTRIM(RTRIM(d.city))) = UPPER(l.city)
WHERE l.city IS NULL;

--Dealer players not in the product master 
SELECT DISTINCT d.player_code 
FROM bronze.raw_dealer_master AS d 
LEFT JOIN(SELECT DISTINCT player_code FROM silver.product_master) AS p 
ON LTRIM(RTRIM(d.player_code)) = p.player_code
WHERE p.player_code IS NULL;


---
SELECT COUNT(*) AS city_player_months_without_dealer 
from(
    SELECT DISTINCT s.month_date, s.city, p.player_code
    FROM silver.dms_sales AS s 
    JOIN silver.product_master AS p ON s.model_code = p.model_code
) AS x
WHERE NOT EXISTS(
    SELECT 1 
    FROM bronze.raw_dealer_master AS d 
    WHERE UPPER(LTRIM(RTRIM(d.city))) = UPPER(x.city)
    AND LTRIM(RTRIM(d.player_code)) = x.player_code
    AND TRY_CONVERT(DATE, d.opening_date, 23) <= EOMONTH (x.month_date)
);