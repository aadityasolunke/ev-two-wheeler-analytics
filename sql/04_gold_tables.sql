USE EV_Analytics;
GO


/* 
----gold.dim_date------
ONE row per month, generated from the sales date range 
Fiscal year runs April-March. Festive Season = October and Noveber
*/
DROP TABLE IF EXISTS gold.dim_date;
CREATE TABLE gold.dim_date(
	date_key INT NOT NULL PRIMARY KEY,
	month_date DATE NOT NULL UNIQUE,
	year_number SMALLINT NOT NULL,
	month_number TINYINT NOT NULL,
	month_name VARCHAR(100) NOT NULL,
	year_month CHAR(7) NOT NULL,
	quarter_number TINYINT NOT NULL,
	fiscal_year VARCHAR(9) NOT NULL,
	fiscal_quarter TINYINT NOT NULL,
	is_festive_season BIT NOT NULL
);
GO 


DECLARE @start DATE = (SELECT MIN(month_date) FROM silver.dms_sales);
DECLARE @end DATE = (SELECT MAX(month_date) FROM silver.dms_sales);

WITH months AS (
	SELECT @start AS month_date
	UNION ALL 
	SELECT DATEADD (MONTH, 1, month_date) FROM months WHERE month_date < @end
),
parts AS (
	SELECT month_date,
		YEAR(month_date) AS y ,
		MONTH(month_date) AS m,
		CASE WHEN MONTH(month_date) >= 4 THEN YEAR(month_date) ELSE YEAR(month_date) - 1 END AS fy_start
		FROM months
)
INSERT INTO gold.dim_date 
	(date_key,month_date, year_number, month_number, month_name, year_month,quarter_number, fiscal_year, fiscal_quarter, is_festive_season)
SELECT 
	y * 10000 + m * 100 + 1,
	month_date,
	y,
	m,
	DATENAME (MONTH, month_date),
	CONVERT(CHAR(7), month_date, 23),
	DATEPART(QUARTER, month_date),
	'FY' + CAST(fy_start AS VARCHAR(4)) + '-' + RIGHT(CAST(fy_start + 1 AS VARCHAR(4)), 2),
	((m - 4 + 12) % 12) /3 + 1 ,
	CASE WHEN m IN (10,11) THEN 1 ELSE 0 END
FROM parts 
OPTION (MAXRECURSION 200);


--data verify queries 
SELECT COUNT(*) AS months, MIN(month_date) AS first_month, MAX(month_date) AS Last_month
FROM gold.dim_date;

--Fiscal years: expect FY2023-24 = 5months, FY2024 = 12, FY2025 = 12, FY2026-27 = 7
SELECT fiscal_year,COUNT(*) AS months FROM gold.dim_date GROUP BY fiscal_year ORDER BY fiscal_year;

-- Festive months : expect 6 (nov 2023, oct+nov 2024, oct+NOV 2025, oct 2026)
SELECT year_month FROM gold.dim_date WHERE is_festive_season = 1 ORDER BY month_date;

--Every sales month finds a date row: expect 0 
SELECT COUNT(DISTINCT s.month_date) AS sales_months_without_date_row
FROM silver.dms_sales AS s 
LEFT JOIN gold.dim_date AS d ON s.month_date = d.month_date
WHERE d.month_date IS NULL;

--Spot-check the fiscal quarter logic: expect April=1 , july=2, october=3, january=4
SELECT month_name, fiscal_quarter FROM gold.dim_date WHERE year_number = 2025 AND month_number IN (1,4,7,10);



/* ---------- Location dimensions: region -> state -> city ----------
   Surrogate keys (INT IDENTITY) are generated here; the source's own ID
   is kept as city_id (the "business key").
   Drop order: child tables first, then parents.
*/

DROP TABLE IF EXISTS gold.dim_location;
DROP TABLE IF EXISTS gold.dim_state;
DROP TABLE IF EXISTS gold.dim_region;
GO 

CREATE TABLE gold.dim_region(
	region_key INT IDENTITY(1,1) PRIMARY KEY,
	region VARCHAR(20) NOT NULL UNIQUE
);

CREATE TABLE gold.dim_state(
	state_key INT IDENTITY(1,1) PRIMARY KEY,
	state VARCHAR(100) NOT NULL UNIQUE,
	region_key INT NOT NULL REFERENCES gold.dim_region (region_key)
);

CREATE TABLE gold.dim_location(
	city_key INT IDENTITY(1,1) PRIMARY KEY,
	city_id VARCHAR(10) NOT NULL UNIQUE,
	city VARCHAR(100) NOT NULL UNIQUE,
	state_key INT NOT NULL REFERENCES gold.dim_state(state_key),
	region_key INT NOT NULL REFERENCES gold.dim_region (region_key),
	city_tier VARCHAR(10) NOT NULL,
	market_type VARCHAR(20) NOT NULL
);
GO


INSERT INTO gold.dim_region(region) 
SELECT DISTINCT region
FROM silver.location_master
ORDER BY region;

INSERT INTO gold.dim_state(state, region_key)
SELECT DISTINCT l.state, r.region_key
FROM silver.location_master AS l 
JOIN gold.dim_region AS r ON l.region = r.region
ORDER BY l.state;

INSERT INTO gold.dim_location (city_id , city, state_key, region_key,city_tier, market_type)
SELECT l.city_id, l.city, s.state_key, r.region_key,l.city_tier, l.market_type
FROM silver.location_master AS l
JOIN gold.dim_state AS s ON l.state = s.state
JOIN gold.dim_region AS r ON l.region = r.region
ORDER BY l.city;


--data verify queries:
--Row counts: expect 4,17,29 
SELECT(SELECT COUNT(*) FROM gold.dim_region) AS regions,
	  (SELECT COUNT(*) FROM gold.dim_state) AS states,
	  (SELECT COUNT(*) FROM gold.dim_location) AS cities;


--Read it back as a hierarchy expect East 4, North 7, South 9 , West 9 
SELECT r.region, COUNT(*) AS cities
FROM gold.dim_location AS l
JOIN gold.dim_region AS r ON l.region_key = r.region_key
GROUP BY r.region 
ORDER BY r.region;

--Consistency: a city's region must match its state's region. 0 
SELECT COUNT(*) AS mimatches 
FROM gold.dim_location AS l 
JOIN gold.dim_state AS s ON l.state_key = s.state_key 
WHERE s.region_key <> l.region_key;


--Every Sales city Finds a dimension row. 0
SELECT COUNT(*) AS sales_without_city_row
FROM silver.dms_sales AS s 
LEFT JOIN gold.dim_location AS d ON s.city = d.city
WHERE d.city IS NULL;

--Look at the result
SELECT TOP 5 l.city_key, l.city_id, l.city, s.state, r.region
FROM gold.dim_location AS l 
JOIN gold.dim_state AS s ON l.state_key = s.state_key
JOIN gold.dim_region AS r ON l.region_key = r.region_key
ORDER BY l.city_key;



/* ---------- Product dimensions: segment, player -> model ----------
   dim_model holds the descriptive attributes of each model (price band,
   battery, motor, range...). Segment and player are stored as keys.
*/

DROP TABLE IF EXISTS gold.dim_model;
DROP TABLE IF EXISTS gold.dim_segment;
DROP TABLE IF EXISTS gold.dim_player;
GO

CREATE TABLE gold.dim_segment(
	segment_key INT IDENTITY(1,1) PRIMARY KEY,
	vehicle_segment VARCHAR(30) NOT NULL UNIQUE
);

CREATE TABLE gold.dim_player(
	player_key INT IDENTITY(1,1) PRIMARY KEY, 
	player_code VARCHAR(30) NOT NULL UNIQUE

);

CREATE TABLE gold.dim_model (
	model_key INT IDENTITY(1,1) PRIMARY KEY, 
	model_code VARCHAR(20) NOT NULL UNIQUE,
	player_key INT  NOT NULL REFERENCES gold.dim_player(player_key),
	segment_key INT NOT NULL REFERENCES gold.dim_segment(segment_key),
	price_band VARCHAR(20) NOT NULL,
	battery_capacity_kwh DECIMAL(5,2) NOT NULL,
	battery_type VARCHAR(10) NOT NULL,
	motor_power_kw DECIMAL(5,2) NOT NULL,
	range_km INT NOT NULL,
	top_speed_kmph INT NOT NULL,
	charging_time_hrs INT NOT NULL,
	is_swappable_battery BIT NOT NULL,
	launch_date DATE NOT NULL
);
GO 


INSERT INTO gold.dim_segment (vehicle_segment) 
SELECT DISTINCT vehicle_segment 
FROM silver.product_master
ORDER BY vehicle_segment;


INSERT INTO gold.dim_player(player_code)
SELECT DISTINCT player_code
FROM silver.product_master
ORDER BY player_code;

INSERT INTO gold.dim_model
	(model_code, player_key, segment_key, price_band, battery_capacity_kwh, battery_type,
	motor_power_kw, range_km, top_speed_kmph, charging_time_hrs, is_swappable_battery, launch_date)
SELECT
	p.model_code, pl.player_key, sg.segment_key, p.price_band, p.battery_capacity_kwh, p.battery_type,
	p.motor_power_kw, p.range_km, p.top_speed_kmph, p.charging_time_hrs, p.is_swappable_battery, p.launch_date
FROM silver.product_master AS p 
JOIN gold.dim_player AS pl ON p.player_code = pl.player_code
JOIN gold.dim_segment AS sg  ON p.vehicle_segment = sg.vehicle_segment
ORDER BY p.model_code;



--verify the data
SELECT (SELECT COUNT(*) FROM gold.dim_segment) AS segment,
	   (SELECT COUNT(*) FROM gold.dim_player) AS players,
	   (SELECT COUNT(*) FROM gold.dim_model) AS models;


--models per segment 
SELECT sg.vehicle_segment, COUNT(*) AS models 
FROM  gold.dim_model AS m 
JOIN gold.dim_segment AS sg ON m.segment_key = sg.segment_key
GROUP BY sg.vehicle_segment
ORDER BY sg.vehicle_segment;


--Every sold model finds a dimension row 
SELECT COUNT(DISTINCT s.model_code) AS sold_models_without_row
FROM silver.dms_sales AS s 
LEFT JOIN gold.dim_model AS m ON s.model_code = m.model_code
WHERE m.model_code IS NULL;

--Every target's segment exists in dim_segment. 
SELECT COUNT(*) AS targets_without_segment
FROM silver.sales_targets AS t 
LEFT JOIN gold.dim_segment AS sg ON t.vehicle_segment = sg.vehicle_segment
WHERE sg.vehicle_segment IS NULL;

--Look At the result 
SELECT TOP 5 m.model_key , m.model_code, pl.player_code, sg.vehicle_segment, m.price_band, m.range_km
FROM gold.dim_model AS m 
JOIN gold.dim_player AS pl ON m.player_key = pl.player_key
JOIN gold.dim_segment AS sg ON m.segment_key = sg.segment_key
ORDER BY m.model_key;



--
/* ---------- gold.dim_channel ----------
   One row per sales channel + use type combination that exists in the data.
*/
DROP TABLE IF EXISTS gold.dim_channel;
CREATE TABLE gold.dim_channel(
	channel_key INT IDENTITY(1,1) PRIMARY KEY,
	sales_channel VARCHAR(20) NOT NULL,
	use_type VARCHAR(20) NOT NULL ,
	CONSTRAINT uq_channel UNIQUE(sales_channel, use_type)
);
GO

INSERT INTO  gold.dim_channel (sales_channel, use_type)
SELECT DISTINCT sales_channel, use_type 
FROM silver.dms_sales
ORDER BY sales_channel, use_type;



--Verify data 
--Dealership/Personal, Fleet/Commercial, Online?personal 
SELECT * FROM gold.dim_channel ORDER BY channel_key ;

-- Every sale finds a channel row. 
SELECT COUNT(*) AS sales_without_channel
FROM silver.dms_sales AS s 
LEFT JOIN gold.dim_channel As c 
	ON s.sales_channel = c.sales_channel AND s.use_type = c.use_type
WHERE c.channel_key IS NULL;


/* ---------- gold.dim_subsidy_scheme and gold.dim_age_group ---------- */
DROP TABLE IF EXISTS gold.dim_subsidy_scheme;
DROP TABLE IF EXISTS gold.dim_age_group;
GO

CREATE TABLE gold.dim_subsidy_scheme(
	subsidy_scheme_key INT IDENTITY(1,1) PRIMARY KEY,
	subsidy_scheme VARCHAR(30) NOT NULL UNIQUE,
	is_subsidised BIT NOT NULL
);

CREATE TABLE gold.dim_age_group(
	age_group_key INT IDENTITY(1,1) PRIMARY KEY,
	age_group  VARCHAR(10) NOT NULL,
	sort_order TINYINT NOT NULL
);
GO

INSERT INTO gold.dim_subsidy_scheme (subsidy_scheme, is_subsidised)
SELECT DISTINCT subsidy_scheme,
	CASE WHEN subsidy_scheme = 'NO Subsidy' THEN 0 ELSE 1 END
FROM silver.finance_subsidy
ORDER BY subsidy_scheme;

INSERT INTO gold.dim_age_group(age_group, sort_order)
SELECT DISTINCT dominant_age_group,
		CASE dominant_age_group WHEN '18-25' THEN 1 WHEN '26-35' THEN 2 
		                        WHEN '36-50' THEN 3 WHEN '50+' THEN 4 END
FROM silver.dms_sales
ORDER BY 2 ;


--verify data 
SELECT * FROM gold.dim_subsidy_scheme;
SELECT * FROM gold.dim_age_group ORDER BY sort_order;



--=============Fact Tables======================

/* ---------- gold.fact_sales ----------
   Grain: one row per sales record (record_id).
   Combines silver.dms_sales + silver.finance_subsidy + silver.service_crm.
*/
DROP TABLE IF EXISTS gold.fact_sales;
CREATE TABLE gold.fact_sales (
	record_id  VARCHAR(20) NOT NULL PRIMARY KEY, 
	date_key INT NOT NULL REFERENCES gold.dim_date(date_key),
	city_key INT NOT NULL REFERENCES gold.dim_location(city_key) ,
	model_key INT NOT NULL REFERENCES gold.dim_model (model_key),
	channel_key INT NOT NULL REFERENCES gold.dim_channel(channel_key),
	subsidy_scheme_key INT NOT NULL REFERENCES gold.dim_subsidy_scheme(subsidy_scheme_key),
	age_group_key INT NOT NULL REFERENCES gold.dim_age_group(age_group_key),

	--sales 
	test_rides INT NOT NULL,
	bookings INT NOT NULL,
	units_sold INT NOT NULL,
	new_registrations INT NOT NULL,

	--price nd revenue 
	avg_selling_price_inr INT NULL,
	is_price_missing BIT NOT NULL,
	revenue_inr BIGINT NULL,

	--subsidy 
	subsidy_per_unit_inr INT NOT NULL,
	total_subsidy_inr BIGINT NOT NULL, 

	--finance 
	finance_penetration_pct DECIMAL(5,2) NULL,
	financed_units DECIMAL(12,2) NULL,
	avg_loan_interest_rate_pct DECIMAL(5,2) NOT NULL,
	avg_down_payment_inr INT NOT NULL,

	--buyer profile 
	first_time_ev_buyer_pct DECIMAL(5,2) NOT NULL,
	first_time_buyer_units DECIMAL(12,2) NOT NULL,

	--service 
	service_tickets INT NOT NULL,
	warranty_claims INT NOT NULL,
	avg_service_cost_inr DECIMAL(10,2) NOT NULL,
	csat_score DECIMAL(4,2) NULL,
	is_csat_invalid BIT NOT NULL,
	avg_running_cost_inr_per_km DECIMAL(5,3) NOT NULL,

	gold_loaded_at DATETIME2 DEFAULT SYSDATETIME()

);
GO

--load data 
INSERT INTO gold.fact_sales
	(record_id,date_key,city_key,model_key,channel_key,subsidy_scheme_key,age_group_key,
	test_rides,bookings,units_sold,new_registrations,
	avg_selling_price_inr,is_price_missing,revenue_inr, 
	subsidy_per_unit_inr,total_subsidy_inr,
	finance_penetration_pct,financed_units,avg_loan_interest_rate_pct, avg_down_payment_inr,
	first_time_ev_buyer_pct, first_time_buyer_units,
	service_tickets,warranty_claims,avg_service_cost_inr,csat_score,is_csat_invalid,
	avg_running_cost_inr_per_km)
SELECT 
	s.record_id , 
	d.date_key, l.city_key, m.model_key, ch.channel_key, ss.subsidy_scheme_key, ag.age_group_key ,
	s.test_rides, s.bookings, s.units_sold,s.new_registrations,
	s.avg_selling_price_inr,
	s.is_price_missing,
	CAST(s.units_sold AS BIGINT) * s.avg_selling_price_inr,
	f.subsidy_per_unit_inr,
	CAST(s.units_sold AS BIGINT) * f.subsidy_per_unit_inr ,
	f.finance_penetration_pct, 
	CAST(s.units_sold * f.finance_penetration_pct / 100.0 AS DECIMAL(12,2)),
	f.avg_loan_interest_rate_pct,
	f.avg_down_payment_inr,
	s.first_time_ev_buyer_pct,
	CAST (s.units_sold * s.first_time_ev_buyer_pct / 100.0 AS DECIMAL(12,2)),
	c.service_tickets, c.warranty_claims, c.avg_service_cost_inr,
	c.csat_score, c.is_csat_invalid, c.avg_running_cost_inr_per_km
FROM silver.dms_sales AS s 
JOIN silver.finance_subsidy   AS f ON s.record_id = f.record_id
JOIN silver.service_crm       AS c ON s.record_id = c.record_id 
LEFT JOIN gold.dim_date       AS d ON s.month_date = d.month_date
LEFT JOIN gold.dim_location   AS l ON s.city = l.city
LEFT JOIN gold.dim_model      AS m ON s.model_code = m.model_code
LEFT JOIN gold.dim_channel    AS ch ON s.sales_channel = ch.sales_channel AND s.use_type = ch.use_type
LEFT JOIN gold.dim_subsidy_scheme AS ss ON f.subsidy_scheme = ss.subsidy_scheme
LEFT JOIN gold.dim_age_group AS ag ON s.dominant_age_group = ag.age_group;
	

--Verify data 
-- 1. Expect 38957
SELECT COUNT(*) AS rows_in_fact FROM gold.fact_sales;

-- 2. Totals must match Silver. Expect units 2900271 in both
SELECT (SELECT SUM(CAST(units_sold AS BIGINT)) FROM gold.fact_sales)  AS gold_units,
       (SELECT SUM(CAST(units_sold AS BIGINT)) FROM silver.dms_sales) AS silver_units;

-- 3. Revenue: expect 311792075900 in both (rows with missing price excluded)
SELECT (SELECT SUM(revenue_inr) FROM gold.fact_sales) AS gold_revenue,
       (SELECT SUM(CAST(units_sold AS BIGINT) * avg_selling_price_inr) FROM silver.dms_sales) AS silver_revenue;

-- 4. Missing-price rows have NULL revenue (not zero). Expect 60 and 60
SELECT SUM(CAST(is_price_missing AS INT)) AS flagged,
       COUNT(*) - COUNT(revenue_inr)      AS null_revenue
FROM gold.fact_sales;

-- 5. Your first real KPI: revenue by fiscal year
SELECT d.fiscal_year, SUM(f.units_sold) AS units, SUM(f.revenue_inr) AS revenue_inr
FROM gold.fact_sales AS f
JOIN gold.dim_date AS d ON f.date_key = d.date_key
GROUP BY d.fiscal_year
ORDER BY d.fiscal_year;

-- 6. The percentages become correct weighted rates. Both should look plausible (percent, between 0 and 100)
SELECT CAST(SUM(first_time_buyer_units) * 100.0 / SUM(units_sold) AS DECIMAL(5,2)) AS first_time_buyer_pct,
       CAST(SUM(financed_units)         * 100.0 / SUM(CASE WHEN financed_units IS NOT NULL THEN units_sold END) AS DECIMAL(5,2)) AS finance_pct
FROM gold.fact_sales;





--Fact Market and Fact target 

DROP TABLE IF EXISTS gold.fact_dealer_network; 
DROP TABLE IF EXISTS gold.fact_targets ;
DROP TABLE IF EXISTS gold.fact_market;

GO

--fact_market
DROP TABLE IF EXISTS gold.fact_market;
CREATE TABLE gold.fact_market(
	date_key INT NOT NULL REFERENCES gold.dim_date(date_key),
	state_key INT NOT NULL REFERENCES gold.dim_state(state_key),
	petrol_price_per_litre DECIMAL(7,2) NOT NULL,
	charging_stations_count INT NOT NULL,
	avg_battery_cost_per_kwh_inr INT NOT NULL,
	ice_two_wheeler_sales INT NOT NULL,
	ev_penetration_pct DECIMAL(5,2) NOT NULL,
	gold_loaded_at DATETIME2 DEFAULT SYSDATETIME(),
	CONSTRAINT pk_fact_market PRIMARY KEY (date_key, state_key)
);
GO

INSERT INTO gold.fact_market
	(date_key, state_key,petrol_price_per_litre, charging_stations_count,
	avg_battery_cost_per_kwh_inr, ice_two_wheeler_sales, ev_penetration_pct)
SELECT d.date_key, st.state_key, m.petrol_price_per_litre, m.charging_stations_count,
	   m.avg_battery_cost_per_kwh_inr ,m.ice_two_wheeler_sales, m.ev_penetration_pct
FROM silver.market_indicators AS m 
LEFT JOIN gold.dim_date AS d ON m.month_date = d.month_date
LEFT JOIN gold.dim_state AS st ON m.state = st.state;


--===GOLD fact_tagets 
DROP TABLE IF EXISTS gold.fact_targets;

CREATE TABLE gold.fact_targets(
	date_key INT NOT NULL REFERENCES gold.dim_date(date_key),
	region_key INT NOT NULL REFERENCES gold.dim_region(region_key),
	segment_key INT NOT NULL REFERENCES gold.dim_segment(segment_key),
	target_units INT NOT NULL,
	gold_loaded_at DATETIME2 DEFAULT SYSDATETIME(),
	CONSTRAINT pk_fact_targets PRIMARY KEY (date_key, region_key, segment_key)
);
GO


INSERT INTO gold.fact_targets (date_key, region_key, segment_key,target_units)
SELECT d.date_key, r.region_key, sg.segment_key, t.target_units
FROM silver.sales_targets AS t 
LEFT JOIN gold.dim_date AS d ON t.month_date = d.month_date 
LEFT JOIN gold.dim_region AS r ON t.region = r.region
LEFT JOIN gold.dim_segment AS sg ON t.vehicle_segment = sg.vehicle_segment;





--Verify data
SELECT (SELECT COUNT(*) FROM gold.fact_market) AS market_rows,
	   (SELECT COUNT(*) FROM gold.fact_targets) AS target_rows;


--total match Silver: target units should be equal in both columns 

SELECT (SELECT SUM(CAST(target_units AS BIGINT)) FROM gold.fact_targets) AS gold_targets,
       (SELECT SUM(CAST(target_units AS BIGINT)) FROM silver.sales_targets) AS silver_targets;



--Full join path every sale finds a amarket row via city -> stte. 
SELECT COUNT(*) AS sales_without_market_row
FROM gold.fact_sales AS f
JOIN gold.dim_location AS l ON f.city_key = l.city_key
LEFT JOIN gold.fact_market AS m ON m.date_key = f.date_key AND m.state_key = l.state_key
WHERE m.state_key IS NULL;


--Actual VS target by fiscal year, built purely from GOLD tables 
WITH actual AS (
    SELECT f.date_key, l.region_key, m.segment_key, SUM(f.units_sold) AS actual_units
    FROM gold.fact_sales AS f
    JOIN gold.dim_location AS l ON f.city_key  = l.city_key
    JOIN gold.dim_model    AS m ON f.model_key = m.model_key
    GROUP BY f.date_key, l.region_key, m.segment_key
)
SELECT d.fiscal_year,
       SUM(a.actual_units) AS actual_units,
       SUM(t.target_units) AS target_units,
       CAST(SUM(a.actual_units) * 100.0 / SUM(t.target_units) AS DECIMAL(6,1)) AS achievement_pct
FROM gold.fact_targets AS t
JOIN actual AS a ON a.date_key = t.date_key AND a.region_key = t.region_key AND a.segment_key = t.segment_key
JOIN gold.dim_date AS d ON d.date_key = t.date_key
GROUP BY d.fiscal_year
ORDER BY d.fiscal_year;


/* ---------- gold.fact_dealer_network ----------
   Grain: month x city x player.
   Calculated from silver.dealer_master (opening dates).
*/

DROP TABLE IF EXISTS gold.fact_dealer_network;
CREATE TABLE gold.fact_dealer_network (
    date_key INT NOT NULL REFERENCES gold.dim_date (date_key),
    city_key INT NOT NULL REFERENCES gold.dim_location (city_key),
    player_key INT NOT NULL REFERENCES gold.dim_player (player_key),
    dealers_active INT NOT NULL,
    exclusive_dealers INT NOT NULL,
    multi_brand_dealers INT NOT NULL,
    new_dealers_opened  INT NOT NULL,
    gold_loaded_at DATETIME2 DEFAULT SYSDATETIME(),
    CONSTRAINT pk_fact_dealer PRIMARY KEY (date_key, city_key, player_key)
);
GO

WITH pairs AS (
    SELECT DISTINCT city, player_code FROM silver.dealer_master
)
INSERT INTO gold.fact_dealer_network
    (date_key, city_key, player_key, dealers_active, exclusive_dealers, multi_brand_dealers, new_dealers_opened)
SELECT
    dd.date_key, l.city_key, pl.player_key,
    COUNT(CASE WHEN dm.opening_date <= EOMONTH(dd.month_date) THEN 1 END),
    COUNT(CASE WHEN dm.opening_date <= EOMONTH(dd.month_date) AND dm.dealer_type = 'Exclusive'   THEN 1 END),
    COUNT(CASE WHEN dm.opening_date <= EOMONTH(dd.month_date) AND dm.dealer_type = 'Multi-brand' THEN 1 END),
    COUNT(CASE WHEN dm.opening_date >= dd.month_date AND dm.opening_date <= EOMONTH(dd.month_date) THEN 1 END)
FROM gold.dim_date AS dd
CROSS JOIN pairs AS p
JOIN gold.dim_location AS l  ON p.city = l.city
JOIN gold.dim_player   AS pl ON p.player_code = pl.player_code
LEFT JOIN silver.dealer_master AS dm ON dm.city = p.city AND dm.player_code = p.player_code
GROUP BY dd.date_key, l.city_key, pl.player_key;




-- 1. Expect 5184
SELECT COUNT(*) AS rows_in_fact FROM gold.fact_dealer_network;

-- 2. Network size at the start and end: expect 783 and 1190 (the same numbers you got from the Silver table)
SELECT SUM(CASE WHEN date_key = 20231101 THEN dealers_active END) AS dealers_nov_2023,
       SUM(CASE WHEN date_key = 20261001 THEN dealers_active END) AS dealers_oct_2026
FROM gold.fact_dealer_network;

-- 3. Total new dealers opened during the period: expect 407
SELECT SUM(new_dealers_opened) AS dealers_opened FROM gold.fact_dealer_network;

-- 4. Types add up to the total: expect 0
SELECT COUNT(*) AS mismatches
FROM gold.fact_dealer_network
WHERE exclusive_dealers + multi_brand_dealers <> dealers_active;

-- 5. Every place that sold vehicles had an active dealer that month: expect 0
SELECT COUNT(*) AS sales_without_dealer
FROM (SELECT DISTINCT f.date_key, f.city_key, m.player_key
      FROM gold.fact_sales AS f
      JOIN gold.dim_model AS m ON f.model_key = m.model_key) AS x
LEFT JOIN gold.fact_dealer_network AS n
       ON n.date_key = x.date_key AND n.city_key = x.city_key AND n.player_key = x.player_key
WHERE n.dealers_active IS NULL OR n.dealers_active = 0;


--data checking 
SELECT (SELECT COUNT(*) FROM silver.dms_sales)       AS sales,
       (SELECT COUNT(*) FROM silver.finance_subsidy) AS finance,
       (SELECT COUNT(*) FROM silver.service_crm)     AS service;


--dimension check
SELECT (SELECT COUNT(*) FROM gold.dim_date)           AS dates,       -- 36
       (SELECT COUNT(*) FROM gold.dim_location)       AS cities,      -- 29
       (SELECT COUNT(*) FROM gold.dim_model)          AS models,      -- 16
       (SELECT COUNT(*) FROM gold.dim_channel)        AS channels,    -- 3
       (SELECT COUNT(*) FROM gold.dim_subsidy_scheme) AS schemes,     -- 4
       (SELECT COUNT(*) FROM gold.dim_age_group)      AS age_groups;  -- 4