{{ config(materialized='view') }}

{#
  Logical Tableau view — Merchant Risk / Merchant Risk / Custom SQL Query.
  Catalog view.sql is already aggregated to (merchant_id, timestamp_added,
  new_frauds, past_180_days) with SUM(gmv) as gmv_30d and MAX(balance) as
  balance_when_banned. This model matches that grain: MetricFlow cannot
  reproduce the 31-day GMV window or FX-converted ledger snapshot via a
  finer grain + simple group-by.

  Source catalog:
  semantic_layer/prompts/src/tableau/merchant_risk/merchant_risk/merchant_fraud_account__83eeafa9_50a7_4c.json
#}

with frauds as (
    select
        ff.merchant_id,
        to_unixtime(cast(ff.date_added as date)) as timestamp_added
    from {{ ref('flagged_fraud') }} as ff
    where ff.date_added is not null
),

fraud_counts as (
    select
        timestamp_added,
        count(*) as new_frauds
    from frauds
    group by timestamp_added
),

recent_frauds as (
    select
        frauds.merchant_id,
        frauds.timestamp_added,
        fraud_counts.new_frauds
    from frauds
    inner join fraud_counts
        on fraud_counts.timestamp_added = frauds.timestamp_added
),

gmv_by_merchant_order as (
    select
        ftd.merchant_id,
        ftd.order_time,
        sum(ftd.gmv) as gmv
    from {{ ref('fact_trans_detail') }} as ftd
    where ftd.dt >= date '2021-11-01'
    group by
        ftd.merchant_id,
        ftd.order_time
),

fx_rates as (
    select
        avg(cast(fx.conversion_rate as double)) as conversion_rate,
        trim(fx.currency_code) as currency_code
    from {{ ref('dim_currency_conversion_rate') }} as fx
    where cast(fx.dt as date) = date_add('day', -2, current_date)
      and fx.rate_type = 1
    group by
        trim(fx.currency_code)
),

ledger_balance as (
    select
        snap.merchant_id,
        sum(
            snap.balance / cast(fx_rates.conversion_rate as bigint)
        ) as balance
    from {{ ref('mps_ledger_service_ledger_account_balance_snapshot') }} as snap
    inner join recent_frauds
        on recent_frauds.merchant_id = snap.merchant_id
    left join fx_rates
        on fx_rates.currency_code = snap.currency
    where snap.balance_type = 'CONFIRMED'
      and cast(substring(snap.created_time, 1, 10) as date)
          = date_add('day', -1, current_date)
    group by
        snap.merchant_id
)

select
    concat(
        coalesce(cast(recent_frauds.merchant_id as varchar), ''),
        '|',
        coalesce(cast(cast(recent_frauds.timestamp_added as bigint) as varchar), '')
    ) as merchant_fraud_account_id,

    -- view.sql selects f.merchant_id (LEFT JOIN fact aggregate), which nulls
    -- merchant_id when no GMV falls in the 31-day window. Use recent_frauds
    -- merchant_id so every fraud flag row keeps its merchant key.
    recent_frauds.merchant_id as merchant_id,

    recent_frauds.timestamp_added as timestamp_added,

    cast(from_unixtime(recent_frauds.timestamp_added) as date) as flag_date,

    recent_frauds.new_frauds as new_frauds,

    case
        when date(from_unixtime(recent_frauds.timestamp_added))
            <= date_add('day', -180, current_date)
            then 'y'
        else 'n'
    end as past_180_days,

    sum(gmv_by_merchant_order.gmv) as gmv_30d,

    max(ledger_balance.balance) as balance_when_banned

from recent_frauds
left join gmv_by_merchant_order
    on recent_frauds.merchant_id = gmv_by_merchant_order.merchant_id
    and recent_frauds.timestamp_added >= gmv_by_merchant_order.order_time
    and gmv_by_merchant_order.order_time
        >= recent_frauds.timestamp_added - 31 * 86400
-- view.sql joins balance on f.merchant_id (fact alias); join on
-- recent_frauds.merchant_id so balance_when_banned populates even when GMV
-- is unmatched (same merchants as the ledger subquery's recent_frauds filter).
left join ledger_balance
    on ledger_balance.merchant_id = recent_frauds.merchant_id
group by
    1,
    2,
    3,
    4,
    5,
    6
