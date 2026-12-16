{{ config(materialized='view') }}

{#
  Tableau logical view: Growth DS / logistic - roko / Custom SQL Query
  (simple_topline).

  Grain: one row per payment-received calendar day (dt) after joining
  pre-aggregated commerce, ProductBoost revenue, ad spend, and 60-day
  repurchase rate.

  Hive column remaps (wrappers, not physical DDL):
    ads.country_spend.date_str → country_spend.spend_day
    ads.country_spend.dt       → country_spend.load_dt
    ads.country_spend.spend    → country_spend.spend_amount (double)
    bi.order_level wishpost_*  → wishpost_*_usd

  Extract / inception windows from view.sql are left as query-time
  filters (not baked in):
    spend_day / dt >= date '2023-01-01'

  Commented wishpost_data_mature = 1 filter in view.sql is not applied.

  Extra SELECT expressions (Tableau calculated fields, not in view.sql
  output list):
    retained_buyers_60 = repurchase_1_60 * buyers  (daily product for
      correct SUM rollup of "60 Day Retained Buyers")
    wp_maturity = dt <= max(dt) over () - 21 days  (FIXED LOD)

  Source catalog:
  semantic_layer/prompts/src/tableau/growth_ds/logistic_roko/simple_topline__7a27de8d_cb16_51.json
#}

with dedupe_country_spend as (
    select
        spend_day as dt,
        install_or_engage,
        country,
        network,
        max_by(spend_amount, load_dt) as spend
    from {{ ref('country_spend') }}
    group by 1, 2, 3, 4
),

daily_spend as (
    select
        dt,
        round(sum(cast(spend as double)), 0) as spend
    from dedupe_country_spend
    group by 1
),

pb as (
    select
        dt,
        round(sum(revenue), 0) as pb_rev
    from {{ ref('dashboard_pb_revenue_by_day') }}
    group by 1
),

commerce as (
    select
        dt,
        sum(mkpl_revenue) as mkpl_revenue,
        sum(wishpost_sales_usd) as wishpost_sales,
        sum(wishpost_costs_usd) as wishpost_costs,
        sum(wishpost_sales_usd) - sum(wishpost_costs_usd) as wishpost_profit,
        sum(gmv) * 0.033 as daily_variable_cost,
        sum(gmv) as gmv,
        count(distinct user_id) as buyers,
        sum(mkpl_revenue) - (sum(gmv) * 0.033) as est_mkpl_revenue_after_variable_cost
    from {{ ref('order_level') }}
    group by 1
),

repurchase as (
    select
        dt,
        1.00 * sum(repurchase_1_60) / count(*) as repurchase_1_60
    from {{ ref('repurchase_60') }}
    group by 1
),

joined as (
    select
        a.dt,
        b.pb_rev,
        a.mkpl_revenue,
        a.wishpost_sales,
        a.wishpost_costs,
        a.wishpost_profit,
        a.daily_variable_cost,
        a.est_mkpl_revenue_after_variable_cost,
        c.spend,
        a.gmv,
        a.buyers,
        d.repurchase_1_60
    from commerce as a
    left join pb as b
        on a.dt = b.dt
    left join daily_spend as c
        on c.dt = a.dt
    left join repurchase as d
        on a.dt = d.dt
)

select
    dt,
    pb_rev,
    mkpl_revenue,
    wishpost_sales,
    wishpost_costs,
    wishpost_profit,
    daily_variable_cost,
    est_mkpl_revenue_after_variable_cost,
    spend,
    gmv,
    buyers,
    repurchase_1_60,
    repurchase_1_60 * buyers as retained_buyers_60,
    case
        when dt <= date_add('day', -21, max(dt) over ()) then true
        else false
    end as wp_maturity
from joined
