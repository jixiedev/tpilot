{{ config(materialized='view') }}

{#
  Tableau logical view: Growth DS / MFP Category / Custom SQL Query.

  events_base_cat (MFP event × product grain) left-joined to:
    - min merchant_price from master_product_variations (product grain)
    - 90d GMV / orders / quantity from fct_transaction_variations
    - 90d impressions / clicks / a2c from daily_commerce_product_metrics
    - 90d avg rating from daily_product_feedback_rating (likely_fake='false')

  Grain: one row per MFP event name × merchant × product × category ×
  discount × campaign window (same as bi.events_base_cat), enriched with
  product price and trailing-90d metrics.

  Source catalog:
  semantic_layer/prompts/src/tableau/growth_ds/mfp_category/base__01d2906b_cf56_10.json
#}

with price as (
    select
        product_id,
        min(merchant_price) as price
    from {{ ref('master_product_variations') }}
    where product_id in (
        select distinct product_id
        from {{ ref('events_base_cat') }}
    )
    group by 1
),

base as (
    select
        product_id,
        sum(gmv_variation) as gmv_90,
        count(distinct order_id) as orders_90,
        sum(quantity) as quantity_90
    from {{ ref('fct_transaction_variations') }}
    where dt >= current_date - interval '90' day
    group by 1
),

impressions as (
    select
        product_id,
        sum(impressions) as impressions_90,
        sum(product_views) as clicks_90,
        sum(add_to_carts) as a2c_90
    from {{ ref('daily_commerce_product_metrics') }}
    where dt >= current_date - interval '90' day
    group by 1
),

rating as (
    select
        b.product_id,
        avg(
            case
                when b.dt >= date_add('day', -90, current_date)
                then cast(b.rating as double)
            end
        ) * 1.00 as rating_90d
    from {{ ref('daily_product_feedback_rating') }} as b
    where b.likely_fake = 'false'
      and b.dt >= date_add('day', -90, current_date)
    group by 1
)

select
    a.name,
    a.merchant_id,
    a.merchant_region,
    a.merchant_country,
    a.bd_rep,
    a.product_id,
    a.category,
    a.l1_name,
    a.l2_name,
    a.discount,
    a.campaign_start_day as start_dt,
    a.campaign_end_day as end_dt,
    a.gmv,
    a.quantity,
    a.orders,
    a.impressions,
    a.clicks,
    a.a2c,
    b.price,
    c.gmv_90,
    c.orders_90,
    c.quantity_90,
    d.impressions_90,
    d.clicks_90,
    d.a2c_90,
    e.rating_90d,
    case when a.gmv > 0 then a.product_id end as product_count,
    case when a.gmv > 0 then a.l1_name end as l1_sold_key,
    case when a.gmv > 0 then a.l2_name end as l2_sold_key
from {{ ref('events_base_cat') }} as a
left join price as b
    on a.product_id = b.product_id
left join base as c
    on a.product_id = c.product_id
left join impressions as d
    on a.product_id = d.product_id
left join rating as e
    on a.product_id = e.product_id
