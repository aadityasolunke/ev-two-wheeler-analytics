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