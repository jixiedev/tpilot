{{ config(materialized='view') }}

{#
  Logical Tableau view — Merchant Risk / Merchant Risk / Custom SQL Query
  (account_balance).
  Catalog view.sql is a single-row KPI extract: COUNT(DISTINCT merchant_id)
  and SUM of FX-converted positive / negative CONFIRMED balances for flagged
  fraud merchants as of T-1, using T-2 SPOT average rates.
  This model keeps snapshot-grain rows after those filters and the FX join so
  MetricFlow count_distinct / sum reproduces the extract aggregates.

  Source catalog:
  semantic_layer/prompts/src/tableau/merchant_risk/merchant_risk/account_balance__74248b3f_e23f_53.json
#}

with fx_rates as (
    select
        avg(cast(fx.conversion_rate as double)) as conversion_rate,
        ltrim(rtrim(fx.currency_code)) as currency_code
    from {{ ref('dim_currency_conversion_rate') }} as fx
    where cast(fx.dt as date) = date_add('day', -2, current_date)
      and fx.rate_type = 1
    group by
        ltrim(rtrim(fx.currency_code))
)

select
    m.balance_snapshot_id,

    cast(m.merchant_id as varchar) as merchant_id,
    cast(m.currency as varchar) as currency,
    cast(m.balance_type as varchar) as balance_type,

    m.balance,
    m.snapshot_day,
    cast(m.created_time as varchar) as created_time,

    fx.conversion_rate as conversion_rate,

    case
        when m.balance > 0 then m.balance / fx.conversion_rate
    end as pos_balance_usd,

    case
        when m.balance < 0 then m.balance / fx.conversion_rate
    end as neg_balance_usd

from {{ ref('mps_ledger_service_ledger_account_balance_snapshot') }} as m
left join fx_rates as fx
    on fx.currency_code = m.currency
where m.balance_type = 'CONFIRMED'
  and cast(substring(m.created_time, 1, 10) as date)
      = date_add('day', -1, current_date)
  and m.merchant_id in (
      select ff.merchant_id
      from {{ ref('flagged_fraud') }} as ff
  )
