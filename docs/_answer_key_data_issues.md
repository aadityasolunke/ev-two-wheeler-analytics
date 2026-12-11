# Answer key — planted data quality issues
**Don't open this until you've profiled the bronze tables yourself.** In a real job nobody hands you this list.

- dms_sales: 1169 rows have city in wrong case or with extra spaces
- dms_sales: 60 rows have blank avg_selling_price_inr
- dms_sales: 40 rows have sales_channel in lowercase (e.g. "online")
- dms_sales: files sales_2024_03.csv and sales_2025_07.csv use DD-MM-YYYY dates instead of YYYY-MM-DD
- dms_sales: files for 2024_08, 2025_12, 2026_05 contain 25 exact duplicate rows each (system re-export)
- product_master: 2 models use Y/N instead of Yes/No in swappable_battery_flag
- location_master: one state has trailing spaces, one region is lowercase
- finance_subsidy: 30 records have null finance_penetration_pct; 20 have subsidy_per_unit_inr as text with commas ("17,500")
- service_crm: 15 rows have csat_score outside the valid 1-5 range (0, -1, 6.5, 9.9)