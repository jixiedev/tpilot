{{ config(materialized='view') }}

{#
  Logical Tableau view — Logistics / Logistics Finance Dashboard New /
  custom_sql_query (finance_monthly_profits_1y).

  Implements catalog view.sql over wishpost.finance_monthly_profits_1y:
  select the latest snapshot partition (dt in (select max(dt) ...)).
  Each partition is a full rolling ~366-day P&L recompute; the max(dt)
  filter is required to avoid multi-partition double-count.

  Grain: one row per (date_type, date_value, delivery_program, country,
  region, is_124) within the latest dt partition.

  business_date is cast(date_value) for MetricFlow agg_time_dimension
  (view.sql exposes raw date_value / select * only).

  Source catalog:
  semantic_layer/prompts/src/tableau/logistics/logistics_finance_dashboard_new/finance_monthly_profits__1y__94ac1e4c_3560_75.json
#}

select
    fmp.dt,
    fmp.date_value,
    cast(fmp.date_value as date) as business_date,
    fmp.date_type,
    fmp.delivery_program,
    fmp.country,
    fmp.region,
    fmp.is_124,
    fmp.time,
    fmp.sales_amount,
    fmp.purchase_amount,
    fmp.pre_tracking_id_cnt,
    fmp.post_tracking_id_cnt
from {{ ref('finance_monthly_profits_1y') }} as fmp
where fmp.dt in (
    select max(dt)
    from {{ ref('finance_monthly_profits_1y') }}
)
