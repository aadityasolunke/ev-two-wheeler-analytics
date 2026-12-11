# Source Systems — EV Two-Wheeler Analytics

Data covers Nov 2023 – Oct 2026. Each folder in `data/source/` represents a different system owned by a different team.

| # | Source system | Owner team | File(s) | Format | Grain (one row = …) | Key |
|---|---|---|---|---|---|---|
| 1 | Dealer Management System (DMS) | Sales | `dms_sales/sales_YYYY_MM.csv` (36 files) | CSV, one file per month | month × city × model × channel × use type | `record_id` |
| 2 | Product Master | R&D / Product | `product/product_master.xlsx` (sheet `Models`) | Excel | one model | `model_code` |
| 3 | Location Master | Operations | `location/location_master.csv` | CSV | one city | `city_id` (joins on `city`) |
| 4 | Finance & Subsidy Portal | Finance | `finance/finance_subsidy.json` (records under `records`) | JSON (API export) | one sales record | `record_id` |
| 5 | Service CRM | After-sales | `service/service_crm.csv` | CSV | one sales record | `record_id` |
| 6 | Market Data Feed | External vendor | `market/market_indicators.json` (records under `data`) | JSON (API export) | month × state | `month_date` + `state` |
| 7 | Sales Targets | Sales planning | `targets/sales_targets.xlsx` (sheet `Targets`) | Excel | month × region × segment | `month_date` + `region` + `vehicle_segment` |
| 8 | Dealer Master | Network / Ops | `dealers/dealer_master.csv` | CSV | one dealer outlet | `dealer_id` |

## Columns NOT in any source (you rebuild these in Gold)

| Metric | How to calculate |
|---|---|
| `revenue_inr` | `units_sold × avg_selling_price_inr` |
| `total_subsidy_inr` | `units_sold × subsidy_per_unit_inr` |
| `dealer_count` | dealers in `dealer_master` for that city + player with `opening_date` ≤ month end |
| `market_share_pct` | model units ÷ total units in the same month |
| `mom_growth_pct`, `yoy_growth_pct` | compare units to previous month / same month last year |
| `fiscal_year`, `festive_season_flag` | derived in `dim_date` (FY = Apr–Mar; festive = Sep–Nov) |
| Test ride → booking %, booking → delivery % | `bookings ÷ test_rides`, `units_sold ÷ bookings` |
| Actual vs target % | `units_sold ÷ target_units` (aggregate to month × region × segment first) |

## Planned target model (Gold layer — star schema)

- **fact_sales** — record_id, date_key, city_key, model_key, channel, use_type, test_rides, bookings, units_sold, registrations, asp, revenue, subsidy fields, finance fields
- **fact_service** — record_id, date_key, city_key, model_key, tickets, warranty claims, service cost, CSAT, running cost/km
- **fact_targets** — date_key, region, segment, target_units
- **fact_market** — date_key, state, petrol price, charging stations, battery cost, ICE sales, EV penetration
- **dim_date**, **dim_model**, **dim_location**, **dim_dealer**
