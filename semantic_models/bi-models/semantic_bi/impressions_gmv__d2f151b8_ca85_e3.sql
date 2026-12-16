{{ config(materialized='view') }}

{#
  Tableau logical view: WishX Business Development / Daily Stats - BD - V2 /
  Custom SQL Query (impressions × GMV datasource).

  Implements catalog view.sql over Hive refs:
    sweeper.impressions_by_day
      LEFT JOIN wish.dim_all_products  (merchant_id via cid = _id)
    LEFT JOIN wish.dim_all_merchants
    LEFT JOIN wish.merchant_authorization (array_agg partner_name → erps)
    LEFT JOIN analytics.merchant_signup_source_table
    LEFT JOIN wish.fact_trans_detail daily txn stats

  Grain: one row per non-CN merchant × date_time_stamp (partition day from
  impressions.dt) for merchant-days with SUM(feed_impressions) >= 500.
  Txn measures are pre-aggregated at merchant × order_date and LEFT JOINed;
  merchants with impressions but no matching orders keep NULL txn columns.
  unique_buyers / unique_prods_sold / prods_w_imps are pre-aggregated
  COUNT DISTINCT — MetricFlow rollup is sum-of-slice distincts.

  date_time_stamp = cast(impressions.dt as date) per view.sql (partition
  day, not from_unixtime(date_time_stamp) PT business day).

  Extract / inception windows from view.sql left as query-time filters
  (not baked in):
    impressions: date_time_stamp (unix) >= 1622489461
                 AND time >= 1622489461
                 AND dt >= date '2022-04-01'
    transactions: order_time >= 1622489461 AND dt >= date '2022-04-01'

  Baked-in population filters (define who/what is counted):
    HAVING SUM(feed_impressions) >= 500
    COALESCE(suspected_country, merchant_country) != 'CN'
    is_ltd_product = 'false' OR is_ltd_product IS NULL
    order_state NOT IN (0, 4, 10)
    order_approved_time IS NOT NULL

  Hive refs (schema__table form where that is the wrapper filename):
    impressions_by_day, dim_all_products, wish__dim_all_merchants,
    wish__merchant_authorization, merchant_signup_source_table,
    fact_trans_detail.

  Source catalog:
  semantic_layer/prompts/src/tableau/wishx_business_development/daily_stats_bd_v2/impressions_gmv__d2f151b8_ca85_e3.json
#}

with imp as (
    select
        dap.merchant_id,
        cast(i.dt as date) as date_time_stamp,
        sum(i.feed_impressions) as feed_impressions,
        count(distinct i.cid) as prods_w_imps
    from {{ ref('impressions_by_day') }} as i
    left join {{ ref('dim_all_products') }} as dap
        on i.cid = dap._id
    -- query-time extract windows (documented; apply at query / SL filter):
    --   i.date_time_stamp >= 1622489461
    --   i.time >= 1622489461
    --   i.dt >= date '2022-04-01'
    group by 1, 2
    having sum(i.feed_impressions) >= 500
),

ma as (
    select
        merchant_id,
        array_agg(partner_name) as erps
    from {{ ref('wish__merchant_authorization') }}
    group by 1
),

stat as (
    select
        t.merchant_id,
        cast(t.dt as date) as order_date,
        sum(t.paid_amount) as gmv,
        sum(t.refund_amount) as refunds,
        count(1) as orders,
        sum(case when t.state = 5 then 1 else 0 end) as refunded_orders,
        sum(t.quantity) as quantity_sold,
        count(distinct t.product_id) as unique_prods_sold,
        count(distinct t.user_id) as unique_buyers,
        sum(
            case
                when t.refund_reason_category not in (4, 17, 28)
                    then t.refund_amount
                else 0
            end
        ) as refunds_excluding_fraud_uc
    from {{ ref('fact_trans_detail') }} as t
    where (t.is_ltd_product = 'false' or t.is_ltd_product is null)
      and t.order_state not in (0, 4, 10)
      and t.order_approved_time is not null
      -- query-time extract windows (documented; apply at query / SL filter):
      --   t.order_time >= 1622489461
      --   t.dt >= date '2022-04-01'
    group by 1, 2
)

select
    concat(
        coalesce(dam.merchant_id, ''),
        '|',
        coalesce(cast(imp.date_time_stamp as varchar), '')
    ) as impressions_gmv_id,

    dam.merchant_id,
    dam.merchant_name,
    dam.merchant_country,
    dam.suspected_country,
    dam.bd_rep,
    dam.is_cn_merchant,
    ms.signup_source,
    -- array_agg → varchar for MetricFlow categorical dimension
    array_join(ma.erps, ',') as erps,

    coalesce(dam.suspected_country, dam.merchant_country) as country,

    imp.feed_impressions,
    imp.prods_w_imps,
    cast(imp.date_time_stamp as date) as date_time_stamp,

    stat.gmv,
    stat.refunds,
    stat.refunds_excluding_fraud_uc,
    stat.quantity_sold,
    stat.unique_buyers,
    stat.unique_prods_sold
from imp
left join {{ ref('wish__dim_all_merchants') }} as dam
    on imp.merchant_id = dam.merchant_id
left join ma
    on dam.merchant_id = ma.merchant_id
left join {{ ref('merchant_signup_source_table') }} as ms
    on dam.merchant_id = ms.merchant_id
left join stat
    on imp.merchant_id = stat.merchant_id
   and imp.date_time_stamp = stat.order_date
where coalesce(dam.suspected_country, dam.merchant_country) != 'CN'
