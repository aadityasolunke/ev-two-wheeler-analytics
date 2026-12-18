USE EV_Analytics;
GO

/* --------------SILVER.DM_SALES-----------------------
	Cleaning rules by profile finding: 
   1. Remove exact duplicate rows (keep one row per record_id)
   2. city: standardise using the location master
   3. sales_channel: consistent capitalisation
   4. month_date: convert both text formats (YYYY-MM-DD, DD-MM-YYYY) to DATE
   5. Numeric text -> INT / DECIMAL
   6. Missing price stays NULL, flagged in is_price_missing

*/

DROP TABLE IF EXISTS silver.dms_sales;
CREATE TABLE silver.dms_sales(
	record_id				VARCHAR(20) NOT NULL PRIMARY KEY,
	month_date				DATE NOT NULL,
	city					VARCHAR (100) NOT NULL ,
	model_code				VARCHAR(20) NOT NULL ,
	sales_channel			VARCHAR(20) NOT NULL,
	use_type				VARCHAR(20) NOT NULL,
	test_rides				INT,
	bookings                INT,
	units_sold				INT,
	new_registrations		INT,
	avg_selling_price_inr   INT NULL,
	is_price_missing		BIT NOT NULL,
	dominant_age_group      VARCHAR(10),
	first_time_ev_buyer_pct DECIMAL(5,2),
	source_file_name        VARCHAR(255),
	silver_loaded_at		DATETIME2 DEFAULT SYSDATETIME()

);
GO


--table check 
SELECT * FROM silver.dms_sales;



--data load with cleaning rules : 
with cleaned AS (
	SELECT 
		s.record_id,

		--two date formats .the pattern test picks the right conversion style.
		CASE WHEN s.month_date LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'
			 THEN TRY_CONVERT(DATE, s.month_date, 23) --YYYY-MM-DD
			 ELSE TRY_CONVERT(DATE, s.month_date,105) --DD-MM-YYYY
		END  AS month_date,

		--take the clean spelling from the location master
		l.city  AS city,
		LTRIM(RTRIM(s.model_code))  AS model_code,

		--first letter upper,rest lower
		UPPER(LEFT(LTRIM(RTRIM(s.sales_channel)),1))
			+LOWER(SUBSTRING(LTRIM(RTRIM(s.sales_channel)), 2,20)) AS sales_channel,
		LTRIM(RTRIM(s.use_type))   AS use_type,

		--text -> numbers
		TRY_CAST(s.test_rides AS INT) AS test_rides,
		TRY_CAST(s.bookings AS INT) AS bookings,
		TRY_CAST(s.units_sold AS INT) AS units_sold,
		TRY_CAST(s.new_registrations AS INT)  AS new_registrations,

		--blank price stays NULL,flagged
		TRY_CAST(s.avg_selling_price_inr AS INT) AS avg_selling_price_inr,
		CASE WHEN s.avg_selling_price_inr IS NULL THEN 1 ELSE 0 END AS is_price_missing,
		

		LTRIM(RTRIM(s.dominant_age_group)) AS dominant_age_group,
		TRY_CAST (s.first_time_ev_buyer_pct AS DECIMAL(5,2)) AS first_time_ev_buyer_pct,
		s.source_file_name,


		--nummber the copies of each record_id; 
		ROW_NUMBER() OVER (PARTITION BY s.record_id ORDER BY s.load_timestamp, s.source_file_name) AS rn
	FROM bronze.raw_dms_sales AS s 
	LEFT JOIN bronze.raw_location_master AS l 
		ON UPPER(LTRIM(RTRIM(s.city))) = UPPER(LTRIM(RTRIM(l.city)))
	)
	INSERT INTO silver.dms_sales
		(record_id, month_date, city, model_code ,sales_channel, use_type,test_rides,
		bookings,units_sold,new_registrations,avg_selling_price_inr,is_price_missing,
		dominant_age_group,first_time_ev_buyer_pct, source_file_name)
	SELECT record_id, month_date,city,model_code, sales_channel,use_type,
		test_rides,bookings,units_sold,new_registrations,avg_selling_price_inr, is_price_missing, dominant_age_group,
		first_time_ev_buyer_pct,source_file_name
	FROM cleaned
	where rn = 1;

--row count expect 38957 (75 duplictes)
SELECT COUNT(*) AS rows_in_silver FROM silver.dms_sales;

--Cities: expect 29 all spelled correctly 
SELECT city COLLATE latin1_General_CS_AS AS city_exact, COUNT(*) AS n
FROM silver.dms_sales
GROUP BY city COLLATE Latin1_General_CS_AS 
ORDER BY city_exact;

--Channels expect exactly Dealership, fleet,Online
SELECT sales_channel COLLATE Latin1_General_CS_AS AS channel_exact, COUNT(*) AS n
FROM silver.dms_sales
GROUP BY sales_channel COLLATE Latin1_General_CS_AS;


--Dates expect 36 months from 2023-11-01 to 2026-10-01
SELECT COUNT(DISTINCT month_date) AS months, MIN(month_date) AS first_month, MAX(month_date) AS last_month
from silver.dms_sales;

--missing prices expect 60 and 60 
SELECT COUNT(*) AS null_prices, SUM(CAST(is_price_missing AS INT)) AS flagged
FROM silver.dms_sales
WHERE avg_selling_price_inr IS NULL;







/* ---------- silver.location_master ----------
   Cleaning rules (from profiling):
   1. Trim spaces on all text columns
   2. region: consistent capitalisation
   (No de-duplication needed: city_id and city are already unique)
*/


DROP TABLE IF EXISTS silver_location_master;
CREATE TABLE silver.location_master(
		city_id  VARCHAR(10) NOT NULL PRIMARY KEY,
		city     VARCHAR(100) NOT NULL UNIQUE,
		state    VARCHAR(100) NOT NULL,
		region   VARCHAR(20) NOT NULL,
		city_tier VARCHAR(10) NOT NULL,
		market_type VARCHAR(255) NOT NULL,
		source_file_name VARCHAR(255),
		silver_loaded_at DATETIME2 DEFAULT SYSDATETIME()
);
GO

INSERT INTO silver.location_master
    (city_id, city, state, region, city_tier, market_type, source_file_name)
SELECT
    LTRIM(RTRIM(city_id)),
    LTRIM(RTRIM(city)),
    LTRIM(RTRIM(state)),
    UPPER(LEFT(LTRIM(RTRIM(region)), 1)) + LOWER(SUBSTRING(LTRIM(RTRIM(region)), 2, 20)),
    LTRIM(RTRIM(city_tier)),
    LTRIM(RTRIM(market_type)),
    source_file_name
FROM bronze.raw_location_master;

--EXPECT 29
SELECT COUNT(*) AS rows_in_silver FROM silver.location_master;

--EXPECT exactly 4 regions 
SELECT region COLLATE Latin1_General_CS_AS AS region_exact, COUNT(*) AS n 
FROM silver.location_master
GROUP BY region COLLATE Latin1_General_CS_AS;

--Trailing-space detector 
SELECT state, DATALENGTH(state) AS bytes, LEN(state) AS letters
FROM silver.location_master
WHERE DATALENGTH(state) <> LEN(state);



/* ---------- silver.product_master ----------
   Cleaning rules (from profiling):
   1. swappable flag: Y/Yes/N/No -> BIT
   2. launch_date: strip time part, convert to DATE
   3. Text -> numeric types; trim text
*/


DROP TABLE IF EXISTS silver.product_master;
CREATE TABLE silver.product_master(
	model_code  VARCHAR(20) NOT NULL PRIMARY KEY,
	player_code VARCHAR(20) NOT NULL,
	vehicle_segment VARCHAR(30) NOT NULL,
	price_band VARCHAR(20) NOT NULL,
	battery_capacity_kwh DECIMAL(5,2) NOT NULL,
	battery_type VARCHAR(10) NOT NULL,
	motor_power_kw DECIMAL(5,2),
	range_km INT NOT NULL,
	top_speed_kmph INT NOT NULL,
	charging_time_hrs DECIMAL(5,2),
	is_swappable_battery BIT NOT NULL,
	launch_date DATE NOT NULL,
	source_file_name VARCHAR(255),
	silver_loaded_at DATETIME2 DEFAULT SYSDATETIME()
);
GO 

INSERT INTO silver.product_master
	(model_code, player_code, vehicle_segment, price_band, battery_capacity_kwh, battery_type,
     motor_power_kw, range_km, top_speed_kmph, charging_time_hrs, is_swappable_battery,launch_date, source_file_name)
SELECT 
	LTRIM(RTRIM(model_code)),
	LTRIM(RTRIM(player_code)),
	LTRIM(RTRIM(vehicle_segment)),
	LTRIM(RTRIM(price_band)),
	TRY_CAST(battery_capacity_kwh AS DECIMAL(5,2)),
	LTRIM(RTRIM(battery_type)),
	TRY_CAST(motor_power_kw AS DECIMAL(5,2)),
	TRY_CAST(range_km AS INT),
	TRY_CAST(top_speed_kmph AS INT),
    TRY_CAST(charging_time_hrs AS DECIMAL(5,2)),
	CASE UPPER(LEFT(LTRIM(RTRIM(swappable_battery_flag)),1))
		WHEN 'Y' THEN 1
		WHEN 'N' THEN 0 
	END,
	TRY_CONVERT(DATE, LEFT(launch_date, 10), 23),
	source_file_name
FROM bronze.raw_product_master;



--Expect 16 rows
SELECT COUNT(*) AS rows_in_silver FROM silver.product_master;

--Expect 13 rows with 0 (NO + N) and 3 rows with 1(yes) 
SELECT is_swappable_battery, COUNT(*) AS n 
FROM silver.product_master
GROUP BY is_swappable_battery;

--Dates should show as pure dates, no time part 
SELECT TOP 5 model_code, launch_date FROM silver.product_master ORDER BY model_code;

--Referential check: any model used in sales but missing from the product master?
SELECT DISTINCT d.model_code 
FROM silver.dms_sales AS d 
LEFT JOIN silver.product_master AS p ON d.model_code = p.model_code 
WHERE p.model_code IS NULL;




/* ---------- silver.finance_subsidy ----------
   Cleaning rules (from profiling):
   1. subsidy_per_unit_inr: remove thousands commas, then cast to INT
   2. Numeric text -> proper types
   3. finance_penetration_pct NULLs stay NULL
*/
DROP TABLE IF EXISTS silver.finance_subsidy;
CREATE TABLE silver.finance_subsidy(
	record_id VARCHAR(20) NOT NULL PRIMARY KEY ,
	subsidy_scheme VARCHAR(30) NOT NULL,
	subsidy_per_unit_inr INT NOT NULL,
	finance_penetration_pct DECIMAL(5,2) NULL,
	avg_loan_interest_rate_pct DECIMAL(5,2) NOT NULL,
	avg_down_payment_inr INT NOT NULL,
	source_file_name VARCHAR(255),
	silver_loaded_at DATETIME2 DEFAULT SYSDATETIME()

);
GO

INSERT INTO silver.finance_subsidy 
	(record_id,subsidy_scheme,subsidy_per_unit_inr,finance_penetration_pct,
	avg_loan_interest_rate_pct,avg_down_payment_inr,source_file_name)
SELECT 
	LTRIM(RTRIM(record_id)),
	LTRIM(RTRIM(subsidy_scheme)),
	TRY_CAST(REPLACE(subsidy_per_unit_inr, ',','') AS INT),
	TRY_CAST(finance_penetration_pct AS DECIMAL(5,2)),
	TRY_CAST(avg_loan_interest_rate_pct AS DECIMAL(5,2)),
	TRY_CAST(avg_down_payment_inr AS INT),
	source_file_name
FROM bronze.raw_finance_subsidy;


-- 1. Expect 38957
SELECT COUNT(*) AS rows_in_silver FROM silver.finance_subsidy;

-- 2. The comma rows are fixed: expect 10000, 5000, 15000
SELECT record_id, subsidy_per_unit_inr
FROM silver.finance_subsidy
WHERE record_id IN ('EV2W-003787', 'EV2W-016953', 'EV2W-024528');

-- 3. Expect 30
SELECT COUNT(*) AS null_fin_pct FROM silver.finance_subsidy WHERE finance_penetration_pct IS NULL;

-- 4. Silver-to-Silver match with sales: expect 38957 and 0
SELECT COUNT(*) AS matched
FROM silver.dms_sales AS s
INNER JOIN silver.finance_subsidy AS f ON s.record_id = f.record_id;





/* ---------- silver.service_crm ----------
   Cleaning rules (from profiling):
   1. Numeric text -> proper types
   2. csat_score outside 1-5 is invalid -> NULL, flagged in is_csat_invalid
*/

DROP TABLE IF EXISTS silver.service_crm;
CREATE TABLE silver.service_crm(
	record_id VARCHAR(20) NOT NULL PRIMARY KEY,
	service_tickets INT NOT NULL,
	warranty_claims INT NOT NULL,
	avg_service_cost_inr DECIMAL(10,2) NOT NULL,
	csat_score DECIMAL (4,2) NULL,
	is_csat_invalid BIT NOT NULL,
	avg_running_cost_inr_per_km DECIMAL(5,3) NOT NULL,
	source_file_name VARCHAR(255),
	silver_loaded_at DATETIME2 DEFAULT SYSDATETIME(),
	CONSTRAINT ck_service_csat CHECK (csat_score BETWEEN 1 AND 5),
	CONSTRAINT ck_service_claims CHECK (warranty_claims <= service_tickets)
);
GO

WITH typed AS (
	SELECT 
		LTRIM(RTRIM(record_id)) AS record_id,
		TRY_CAST(service_tickets AS INT) AS service_tickets,
		TRY_CAST(warranty_claims AS INT) AS warranty_claims,
		TRY_CAST(avg_service_cost_inr AS DECIMAL(10,2)) AS avg_service_cost_inr,
		TRY_CAST(csat_score AS DECIMAL(4,2) ) AS csat_raw,
		TRY_CAST(avg_running_cost_inr_per_km AS DECIMAL(5,3)) AS avg_running_cost_inr_per_km,
		source_file_name
	FROM bronze.raw_service_crm
)
INSERT INTO silver.service_crm
	(record_id , service_tickets, warranty_claims, avg_service_cost_inr, csat_score,is_csat_invalid,
	avg_running_cost_inr_per_km,source_file_name)
SELECT
	record_id , service_tickets, warranty_claims, avg_service_cost_inr,
	CASE WHEN csat_raw BETWEEN 1 AND 5 THEN csat_raw END,
	CASE WHEN csat_raw IS NULL OR csat_raw NOT BETWEEN 1 AND 5 THEN 1 ELSE 0 END,
	avg_running_cost_inr_per_km, source_file_name
FROM typed;


--value check query 
SELECT COUNT(*) AS row_in_silver FROM silver.service_crm;

--EXPECT 15 AND 15 
SELECT SUM(CAST(is_csat_invalid AS INT)) AS flagged,
	COUNT(*) - COUNT(csat_score) AS null_csat
from silver.service_crm;

--EXPECT MIN ABOUT 3.5 AND MAX ABOUT 4.90 
SELECT MIN(csat_score) AS min_csat, MAX(csat_score) AS max_csat FROM silver.service_crm;


--SILVER TO SILVER MATCH WITH SALES
SELECT COUNT(*) AS matched
FROM silver.dms_sales AS s 
INNER JOIN silver.service_crm AS c ON s.record_id = c.record_id;


/* ---------- silver.market_indicators ----------
   Profiling found no quality issues, so Silver only converts types.
   Grain: one row per month + state.
*/
DROP TABLE IF EXISTS silver.market_indicators;
CREATE TABLE silver.market_indicators(
	month_date DATE NOT NULL,
	state VARCHAR(100) NOT NULL,
	petrol_price_per_litre DECIMAL(7,2) NOT NULL,
	charging_stations_count INT NOT NULL,
	avg_battery_cost_per_kwh_inr INT NOT NULL,
	ice_two_wheeler_sales INT NOT NULL,
	ev_penetration_pct DECIMAL(5,2) NOT NULL,
	source_file_name VARCHAR(255),
	silver_loaded_at DATETIME2 DEFAULT SYSDATETIME(),
	CONSTRAINT pk_market PRIMARY KEY (month_date, state),
	CONSTRAINT ck_market_pct CHECK (ev_penetration_pct BETWEEN 0 AND 100)
);
GO

INSERT INTO silver.market_indicators
	(month_date,state, petrol_price_per_litre,charging_stations_count,
	avg_battery_cost_per_kwh_inr, ice_two_wheeler_sales, ev_penetration_pct, source_file_name)

SELECT 
	 TRY_CONVERT(DATE, month_date, 23),
    LTRIM(RTRIM(state)),
    TRY_CAST(petrol_price_per_litre AS DECIMAL(7,2)),
    TRY_CAST(charging_stations_count AS INT),
    TRY_CAST(avg_battery_cost_per_kwh_inr AS INT),
    TRY_CAST(ice_two_wheeler_sales AS INT),
    TRY_CAST(ev_penetration_pct AS DECIMAL(5,2)),
    source_file_name
FROM bronze.raw_market_indicators;


/* ---------- silver.sales_targets ----------
   Profiling found no quality issues, so Silver only converts types.
   Grain: one row per month + region + segment.
*/

DROP TABLE IF EXISTS silver.sales_targets;
CREATE TABLE silver.sales_targets(
	fiscal_year VARCHAR(9) NOT NULL,
	month_date  DATE NOT NULL,
	region  VARCHAR(20) NOT NULL,
	vehicle_segment VARCHAR(30) NOT NULL,
	target_units INT NOT NULL,
	source_file_name VARCHAR(255),
	silver_loaded_at DATETIME2 DEFAULT SYSDATETIME(),
	CONSTRAINT pk_targets PRIMARY KEY (month_date, region, vehicle_segment),
	CONSTRAINT ck_targets_positive CHECK (target_units > 0 )

);
GO 

INSERT INTO silver.sales_targets
	(fiscal_year, month_date, region, vehicle_segment, target_units, source_file_name)
SELECT 
	LTRIM(RTRIM(fiscal_year)),
	TRY_CONVERT(DATE, month_date, 23),
	LTRIM(RTRIM(region)),
	LTRIM(RTRIM(vehicle_segment)),
	TRY_CAST(target_units AS INT),
	source_file_name
FROM bronze.raw_sales_targets;



--expect 400 
USE EV_Analytics;

SElECT COUNT(*) AS rows_in_silver FROM silver.sales_targets;


--expect 36 months, 4 regions, 3 segments 
SELECT COUNT(DISTINCT month_date) AS months, COUNT(DISTINCT region) AS regions,
	COUNT(DISTINCT vehicle_segment) AS segments
FROM silver.sales_targets


--actual vs target for latest month 
SELECT t.region, t.vehicle_segment,t.target_units, a.actual_units,
CAST (a.actual_units * 100/ t.target_units AS DECIMAL(6,1)) AS achivement_pct
FROM silver.sales_targets AS t
JOIN (
	SELECT s.month_date, l.region, p.vehicle_segment, SUM(s.units_sold)AS actual_units
	FROM silver.dms_sales AS s
	JOIN silver.location_master AS l  ON s.city =l.city
	JOIN silver.product_master AS p on  s.model_code = p.model_code
	GROUP BY s.month_date, l.region, p.vehicle_segment 
) AS a ON a.month_date = t.month_date AND a.region = t.region AND a.vehicle_segment = t.vehicle_segment
WHERE t.month_date = '2026-10-01'
ORDER BY t.region, t.vehicle_segment;

/* ---------- silver.dealer_master ----------
   Profiling found no quality issues, so Silver only converts types and trims text.
   Grain: one row per dealer outlet.
*/
DROP TABLE IF EXISTS silver.dealer_master;
CREATE TABLE silver.dealer_master(
	dealer_id VARCHAR(30) NOT NULL PRIMARY KEY,
	city VARCHAR(100) NOT NULL,
	player_code VARCHAR(20) NOT NULL,
	dealer_type VARCHAR(20) NOT NULL,
	opening_date DATE NOT NULL,
	status VARCHAR(20) NOT NULL,
	source_file_name VARCHAR(255),
	silver_loaded_at DATETIME2 DEFAULT SYSDATETIME()
);
GO 

INSERT INTO silver.dealer_master 
	(dealer_id, city, player_code, dealer_type, opening_date, status, source_file_name)
SELECT 
	LTRIM(RTRIM(dealer_id)),
	LTRIM(RTRIM(city)),
	LTRIM(RTRIM(player_code)),
	LTRIM(RTRIM(dealer_type)),
	TRY_CONVERT(DATE, opening_date, 23),
	LTRIM(RTRIM(status)),
	source_file_name
FROM bronze.raw_dealer_master;




-----verify 
SELECT COUNT(*) AS rows_in_silver FROM silver.dealer_master;

--Expect two types only  Exclusive and multi-brand 
SELECT dealer_type, COUNT(*) AS n FROM silver.dealer_master GROUP BY dealer_type;

--Network growth: a first preview of the dealer_count you'll rebuild in GOLD .
--Expect 783 dealer open at the start of the data period and 1190 at the end.
SELECT 
	SUM(CASE WHEN opening_date <= '2023-11-30' THEN 1 ELSE 0 END) AS dealer_end_nov_2023,
	SUM(CASE WHEN opening_date <= '2026-10-31' THEN 1 ELSE 0 END) AS dealers_end_oct_2026
FROM silver.dealer_master;