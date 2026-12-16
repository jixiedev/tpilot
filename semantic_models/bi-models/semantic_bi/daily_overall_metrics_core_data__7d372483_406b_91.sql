{{ config(materialized='view') }}

{#
  Tableau logical view: Pricing / MFP Summary Statistics / Custom SQL Query.
  Implements catalog view.sql over four Hive wrappers via ref().

  Grain: one row per calendar day (dt) after daily rollups of buyers / GMV /
  DAU funnel / CTR / fraud-excluded GMV. Catalog extract window
  dt >= '2023-01-01' is left as a query-time filter (not baked in).

  Calendar helpers (week_of_year, month_of_year, weekday_name, month1,
  week_category) implement Tableau DATEPART / DATENAME / calculated fields.
  Component columns (daily_buyers, transactions, daily_a2c_users,
  product_views, impressions) support ratio metrics for multi-day rollups.
#}

with daily_transaction_data as (
    select
        a.dt,
        count(distinct a.user_id) as daily_buyers,
        round(sum(a.gmv_variation), 0) as gmv,
        count(distinct a.transaction_id) as transactions
    from {{ ref('fct_transaction_variations') }} as a
    group by 1
),

get_daily_funnel_data as (
    select
        f.dt,
        count(distinct case when f.num_clicks > 0 then f.user_id end) as daily_click_users,
        count(distinct case when f.num_a2c_actions > 0 then f.user_id end) as daily_a2c_users,
        count(distinct f.user_id) as dau
    from {{ ref('fct_dau') }} as f
    group by 1
),

get_daily_ctr as (
    select
        m.dt,
        sum(m.product_views) as product_views,
        sum(m.impressions) as impressions,
        sum(m.product_views) * 1.000 / sum(m.impressions) * 1.000 as ctr
    from {{ ref('daily_commerce_product_metrics') }} as m
    group by 1
),

txn_gmv as (
    select
        t.dt,
        sum(t.gmv) as gmv_excl_fraud
    from {{ ref('fact_trans_detail') }} as t
    where t.state in (1, 3, 5)
      and (
          t.refund_reason_category not in (4, 17, 40, 54, 1105)
          or t.refund_reason_category is null
      )
    group by 1
)

select
    a.dt,
    c.ctr,
    b.dau,
    b.daily_a2c_users * 1.000 / b.dau as a2c_rate,
    a.daily_buyers * 1.000 / b.dau as conversion_rate,
    round(a.gmv / a.transactions, 2) as atv,
    a.gmv,
    d.gmv_excl_fraud,

    -- Additive components for MetricFlow ratio metrics (multi-day rollups)
    a.daily_buyers,
    a.transactions,
    b.daily_a2c_users,
    b.daily_click_users,
    c.product_views,
    c.impressions,

    -- Tableau DATEPART / DATENAME helpers (avoid reserved names week/month)
    week(a.dt) as week_of_year,
    month(a.dt) as month_of_year,
    date_format(a.dt, '%W') as weekday_name,

    -- Catalog Month1: formula uses [week], not raw dt (bound_formula mis-binds dt)
    case
        when week(a.dt) <= 5 then 'January'
        when week(a.dt) > 5 and week(a.dt) <= 9 then 'February'
        when week(a.dt) > 9 and week(a.dt) <= 13 then 'March'
    end as month1,

    -- Catalog Week Category / Week Category (copy): formula uses [week]
    case
        when week(a.dt) in (5, 9, 13) then 'Last week'
        when week(a.dt) in (4, 8, 12) then 'Second to Last week'
        else 'Other'
    end as week_category

from daily_transaction_data as a
left join get_daily_funnel_data as b
    on a.dt = b.dt
left join get_daily_ctr as c
    on a.dt = c.dt
left join txn_gmv as d
    on a.dt = d.dt
