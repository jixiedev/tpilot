{{ config(materialized='view') }}

{#
  Tableau logical view: Merchant Payable / ChinaPost Subsidy (new format) /
  custom_sql_query.

  Catalog view.sql aggregates to rebate_time (day from rebate_time varchar) ×
  localized_currency with SUM(amounts) and COUNT(transaction_id), filtered to
  event = 3 (CREATE). This model keeps CREATE-event grain so MetricFlow can
  reproduce that rollup via sum/count + group-by on rebate_time and
  localized_currency.

  Extract window cs.time >= 1546329600 (2019-01-01 00:00:00 CST /
  08:00:00 UTC) is left as a query-time filter (not baked).

  Source catalog:
  semantic_layer/prompts/src/tableau/merchant_payable/chinapost_subsidy_new_format/custom_sql_query_sweeper__3933a1e3_32a4_11.json
#}

select
    cs.chinapost_subsidy_event_id,
    cs.transaction_id,
    -- view.sql: SUBSTRING(rebate_time, 1, 10) AS rebate_time (day grain)
    cs.rebate_date as rebate_time,
    cs.localized_currency,
    cs.rebate_amount,
    cs.cny_amount,
    cs.usd_amount,
    cs.localized_rebate_amount,
    -- exposed for query-time extract window: time >= 1546329600
    cs.time
from {{ ref('chinapost_subsidy') }} as cs
where cs.event = 3
