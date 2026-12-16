{{ config(materialized='view') }}

{#
  Tableau Custom SQL — Growth DS / Category Management / Custom SQL Query
  (W Commerce weekly category commerce funnel).
  Grain: one row per week × merchant_region × merchant_country × buyer_region ×
  buyer_country × category × l1_name × l2_name × leaf_name after successive
  FULL OUTER JOINs of GMV, refunds, merchant GMV, commission revenue,
  chargebacks, engagement, NPS, and rating siblings.
  Aliases: num_unique_orders → unique_orders;
    merchant_eat_cost_in_usd → merchant_eat_cost;
    merchant_tax_paid_usd → merchant_tax_paid;
    merchant_tax_merch_eat_usd → merchant_tax_merch_eat.
  Extract window date(week) >= date_trunc('week', current_date - interval '240' day)
  left as query-time filter.
  Note: weekly_category_comrev is FRS-grained (is_frs); Tableau FOJ omits is_frs
  so unmatched FRS siblings can fan out — same as view.sql.
#}

with main as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.buyer_region, b.buyer_region) as buyer_region,
        coalesce(a.buyer_country, b.buyer_country) as buyer_country,
        coalesce(a.category, b.category) as category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        coalesce(a.l2_name, b.l2_name) as l2_name,
        coalesce(a.leaf_name, b.leaf_name) as leaf_name,
        a.gmv,
        a.quantity,
        a.num_unique_orders,
        a.pids_sold,
        a.num_txns,
        a.num_buyers,
        b.refunded_amount
    from {{ ref('weekly_category_gmv') }} as a
    full outer join {{ ref('weekly_category_refunds') }} as b
        on a.week = b.week
        and a.category = b.category
        and a.l1_name = b.l1_name
        and a.l2_name = b.l2_name
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.buyer_country = b.buyer_country
        and a.buyer_region = b.buyer_region
        and a.leaf_name = b.leaf_name
),

main2 as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.buyer_region, b.buyer_region) as buyer_region,
        coalesce(a.buyer_country, b.buyer_country) as buyer_country,
        coalesce(a.category, b.category) as category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        coalesce(a.l2_name, b.l2_name) as l2_name,
        coalesce(a.leaf_name, b.leaf_name) as leaf_name,
        a.gmv,
        a.quantity,
        a.num_unique_orders,
        a.pids_sold,
        a.num_txns,
        a.num_buyers,
        a.refunded_amount,
        b.merchant_gmv
    from main as a
    full outer join {{ ref('weekly_category_merchant') }} as b
        on a.week = b.week
        and a.category = b.category
        and a.l1_name = b.l1_name
        and a.l2_name = b.l2_name
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.buyer_country = b.buyer_country
        and a.buyer_region = b.buyer_region
        and a.leaf_name = b.leaf_name
),

main3 as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.buyer_region, b.buyer_region) as buyer_region,
        coalesce(a.buyer_country, b.buyer_country) as buyer_country,
        coalesce(a.category, b.category) as category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        coalesce(a.l2_name, b.l2_name) as l2_name,
        coalesce(a.leaf_name, b.leaf_name) as leaf_name,
        a.gmv,
        a.quantity,
        a.num_unique_orders,
        a.pids_sold,
        a.num_txns,
        a.num_buyers,
        a.refunded_amount,
        a.merchant_gmv,
        b.net_gmv,
        b.paid_merchant_usd,
        b.merchant_eat_cost_in_usd,
        b.tax_cost,
        b.merchant_tax_paid_usd,
        b.merchant_tax_merch_eat_usd
    from main2 as a
    full outer join {{ ref('weekly_category_comrev') }} as b
        on a.week = b.week
        and a.category = b.category
        and a.l1_name = b.l1_name
        and a.l2_name = b.l2_name
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.buyer_country = b.buyer_country
        and a.buyer_region = b.buyer_region
        and a.leaf_name = b.leaf_name
),

main4 as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.buyer_region, b.buyer_region) as buyer_region,
        coalesce(a.buyer_country, b.buyer_country) as buyer_country,
        coalesce(a.category, b.category) as category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        coalesce(a.l2_name, b.l2_name) as l2_name,
        coalesce(a.leaf_name, b.leaf_name) as leaf_name,
        a.gmv,
        a.quantity,
        a.num_unique_orders as unique_orders,
        a.pids_sold,
        a.num_txns,
        a.num_buyers,
        a.refunded_amount,
        a.merchant_gmv,
        a.net_gmv,
        a.paid_merchant_usd,
        a.merchant_eat_cost_in_usd as merchant_eat_cost,
        a.tax_cost,
        a.merchant_tax_paid_usd as merchant_tax_paid,
        a.merchant_tax_merch_eat_usd as merchant_tax_merch_eat,
        b.cb_gmv
    from main3 as a
    full outer join {{ ref('weekly_category_cb') }} as b
        on a.week = b.week
        and a.category = b.category
        and a.l1_name = b.l1_name
        and a.l2_name = b.l2_name
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.buyer_country = b.buyer_country
        and a.buyer_region = b.buyer_region
        and a.leaf_name = b.leaf_name
),

main5 as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.buyer_region, b.buyer_region) as buyer_region,
        coalesce(a.buyer_country, b.buyer_country) as buyer_country,
        coalesce(a.category, b.category) as category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        coalesce(a.l2_name, b.l2_name) as l2_name,
        coalesce(a.leaf_name, b.leaf_name) as leaf_name,
        a.gmv,
        a.quantity,
        a.unique_orders,
        a.pids_sold,
        a.num_txns,
        a.num_buyers,
        a.refunded_amount,
        a.merchant_gmv,
        a.net_gmv,
        a.paid_merchant_usd,
        a.merchant_eat_cost,
        a.tax_cost,
        a.merchant_tax_paid,
        a.merchant_tax_merch_eat,
        a.cb_gmv,
        b.pid_w_impressions,
        b.a2c,
        b.impressions,
        b.clicks
    from main4 as a
    full outer join {{ ref('weekly_category_engagement') }} as b
        on a.week = b.week
        and a.category = b.category
        and a.l1_name = b.l1_name
        and a.l2_name = b.l2_name
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.buyer_country = b.buyer_country
        and a.buyer_region = b.buyer_region
        and a.leaf_name = b.leaf_name
),

main6 as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.buyer_region, b.buyer_region) as buyer_region,
        coalesce(a.buyer_country, b.buyer_country) as buyer_country,
        coalesce(a.category, b.category) as category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        coalesce(a.l2_name, b.l2_name) as l2_name,
        coalesce(a.leaf_name, b.leaf_name) as leaf_name,
        a.gmv,
        a.quantity,
        a.unique_orders,
        a.pids_sold,
        a.num_txns,
        a.num_buyers,
        a.refunded_amount,
        a.merchant_gmv,
        a.net_gmv,
        a.paid_merchant_usd,
        a.merchant_eat_cost,
        a.tax_cost,
        a.merchant_tax_paid,
        a.merchant_tax_merch_eat,
        a.cb_gmv,
        a.pid_w_impressions,
        a.a2c,
        a.impressions,
        a.clicks,
        b.nps
    from main5 as a
    full outer join {{ ref('weekly_category_nps') }} as b
        on a.week = b.week
        and a.category = b.category
        and a.l1_name = b.l1_name
        and a.l2_name = b.l2_name
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.buyer_country = b.buyer_country
        and a.buyer_region = b.buyer_region
        and a.leaf_name = b.leaf_name
),

main7 as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.buyer_region, b.buyer_region) as buyer_region,
        coalesce(a.buyer_country, b.buyer_country) as buyer_country,
        coalesce(a.category, b.category) as category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        coalesce(a.l2_name, b.l2_name) as l2_name,
        coalesce(a.leaf_name, b.leaf_name) as leaf_name,
        a.gmv,
        a.quantity,
        a.unique_orders,
        a.pids_sold,
        a.num_txns,
        a.num_buyers,
        a.refunded_amount,
        a.merchant_gmv,
        a.net_gmv,
        a.paid_merchant_usd,
        a.merchant_eat_cost,
        a.tax_cost,
        a.merchant_tax_paid,
        a.merchant_tax_merch_eat,
        a.cb_gmv,
        a.pid_w_impressions,
        a.a2c,
        a.impressions,
        a.clicks,
        a.nps,
        b.rating
    from main6 as a
    full outer join {{ ref('weekly_category_rating') }} as b
        on a.week = b.week
        and a.category = b.category
        and a.l1_name = b.l1_name
        and a.l2_name = b.l2_name
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.buyer_country = b.buyer_country
        and a.buyer_region = b.buyer_region
        and a.leaf_name = b.leaf_name
)

select
    concat(
        coalesce(cast(main7.week as varchar), ''), '|',
        coalesce(main7.merchant_region, ''), '|',
        coalesce(main7.merchant_country, ''), '|',
        coalesce(main7.buyer_region, ''), '|',
        coalesce(main7.buyer_country, ''), '|',
        coalesce(main7.category, ''), '|',
        coalesce(main7.l1_name, ''), '|',
        coalesce(main7.l2_name, ''), '|',
        coalesce(main7.leaf_name, '')
    ) as w_commerce_row_id,

    cast(main7.week as date) as week_start,

    main7.merchant_region,
    main7.merchant_country,
    main7.buyer_region,
    main7.buyer_country,
    main7.category,
    main7.l1_name,
    main7.l2_name,
    main7.leaf_name,

    main7.gmv,
    main7.quantity,
    main7.unique_orders,
    main7.pids_sold,
    main7.num_txns,
    main7.num_buyers,
    main7.refunded_amount,
    main7.merchant_gmv,
    main7.net_gmv,
    main7.paid_merchant_usd,
    main7.merchant_eat_cost,
    main7.tax_cost,
    main7.merchant_tax_paid,
    main7.merchant_tax_merch_eat,
    main7.cb_gmv,
    main7.pid_w_impressions,
    main7.a2c,
    main7.impressions,
    main7.clicks,
    main7.nps,
    main7.rating
from main7
where main7.category is not null
