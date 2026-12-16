{{ config(materialized='view') }}

{#
  Tableau logical view: WishX Business Development / Daily Stats - BD - V2 /
  Custom SQL Query (sweeper impressions datasource).

  Implements catalog view.sql over Hive refs:
    wish.dim_all_merchants
      LEFT JOIN core_data.dim_all_countries
      LEFT JOIN supply.merchant_quality_score
    LEFT JOIN (
      sweeper.new_daily_country_segmented_impressions
        LEFT JOIN wish.dim_all_products
        LEFT JOIN analytics.true_tags_clean
      ) weekly impressions
    LEFT JOIN wish.fact_trans_detail weekly txn stats

  Grain: one row per
    (merchant_region, country_code, category_name, subcategory_name,
     card_type, wss_tier, imp_dt)
  with pre-aggregated merchants / products_w_imps / impressions / gmv /
  refunds / orders / quantity. MetricFlow rolls these up via group-by
  (sum-of-slice for the pre-aggregated COUNT DISTINCT columns).

  imp_dt = date_trunc('week', cast(dt as date)) — week grain.

  Extract / inception windows from view.sql left as query-time filters
  (not baked in):
    impressions: dt >= date '2022-04-01' AND time >= 1640975400
    transactions: order_time >= 1640975400 AND dt >= date '2022-04-01'

  Baked-in population filters (define who/what is counted):
    order_approved_time is not null
    order_state not in (0, 4, 10)

  Hive wrapper adaptations (parity preserved):
    - sweeper wrapper exposes physical "count" as impressions
    - wish.dim_all_merchants wrapper file is wish__dim_all_merchants

  Source catalog:
  semantic_layer/prompts/src/tableau/wishx_business_development/daily_stats_bd_v2/custom_sql_query_sweeper__f78f9ab0_e043_8f.json
#}

with merch as (
    select distinct
        dam.merchant_id,
        dam.merchant_name,
        dam.merchant_country,
        from_unixtime(dam.reg_time) as reg_time,
        dam.suspected_country,
        dam.bd_rep,
        dam.signup_source,
        dam.partner_name,
        dac.region,
        dac.sub_region,
        dac.continent,
        mqs.score,
        mqs.wss_tier,
        mqs.card_type
    from {{ ref('wish__dim_all_merchants') }} as dam
    left join {{ ref('dim_all_countries') }} as dac
        on coalesce(dam.suspected_country, dam.merchant_country) = dac.country_code
    left join {{ ref('merchant_quality_score') }} as mqs
        on dam.merchant_id = mqs.merchant_id
),

imp as (
    select
        date_trunc('week', cast(i.dt as date)) as imp_dt,
        dap.merchant_id,
        i.cid,
        ttc.category_name,
        ttc.subcategory_name,
        i.country_code,
        sum(i.impressions) as imps
    from {{ ref('new_daily_country_segmented_impressions') }} as i
    left join {{ ref('dim_all_products') }} as dap
        on i.cid = dap._id
    left join {{ ref('true_tags_clean') }} as ttc
        on i.cid = ttc.product_id
    group by 1, 2, 3, 4, 5, 6
),

txn as (
    select
        t.product_id,
        date_trunc('week', cast(t.dt as date)) as txn_dt,
        t.shipping_country,
        sum(t.paid_amount) as gmv,
        sum(t.refund_amount) as refunds,
        count(1) as orders,
        sum(t.quantity) as quantity
    from {{ ref('fact_trans_detail') }} as t
    where t.order_approved_time is not null
      and t.order_state not in (0, 4, 10)
    group by 1, 2, 3
)

select
    concat(
        coalesce(
            case
                when coalesce(merch.suspected_country, merch.merchant_country) = 'CN' then 'CN'
                when coalesce(merch.suspected_country, merch.merchant_country) = 'US' then 'US'
                when coalesce(merch.suspected_country, merch.merchant_country) = 'BR' then 'BR'
                when merch.continent = 'Europe' then 'Europe'
                else 'ROW'
            end,
            ''
        ),
        '|',
        coalesce(imp.country_code, ''),
        '|',
        coalesce(imp.category_name, ''),
        '|',
        coalesce(imp.subcategory_name, ''),
        '|',
        coalesce(merch.card_type, ''),
        '|',
        coalesce(merch.wss_tier, ''),
        '|',
        coalesce(cast(imp.imp_dt as varchar), '')
    ) as sweeper_bd_stats_id,
    case
        when coalesce(merch.suspected_country, merch.merchant_country) = 'CN' then 'CN'
        when coalesce(merch.suspected_country, merch.merchant_country) = 'US' then 'US'
        when coalesce(merch.suspected_country, merch.merchant_country) = 'BR' then 'BR'
        when merch.continent = 'Europe' then 'Europe'
        else 'ROW'
    end as merchant_region,
    imp.country_code,
    imp.category_name,
    imp.subcategory_name,
    merch.card_type,
    merch.wss_tier,
    imp.imp_dt,
    count(distinct merch.merchant_id) as merchants,
    count(distinct imp.cid) as products_w_imps,
    sum(imp.imps) as impressions,
    sum(txn.gmv) as gmv,
    sum(txn.refunds) as refunds,
    sum(txn.orders) as orders,
    sum(txn.quantity) as quantity
from merch
left join imp
    on merch.merchant_id = imp.merchant_id
left join txn
    on imp.cid = txn.product_id
   and imp.country_code = txn.shipping_country
   and imp.imp_dt = txn.txn_dt
group by 1, 2, 3, 4, 5, 6, 7, 8
