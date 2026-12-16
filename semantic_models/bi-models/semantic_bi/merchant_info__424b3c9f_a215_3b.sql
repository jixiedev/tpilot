{{ config(materialized='view') }}

{#
  Tableau logical view: Growth DS / Category Management / Custom SQL Query
  (merchant_info). Implements catalog view.sql over Hive refs.

  Grain (UNION ALL of four taxonomy levels):
    overall  — week × merchant_region × merchant_country
               (category / l1_name / l2_name NULL)
    category — week × merchant_region × merchant_country × category
               (l1_name / l2_name NULL; category IS NOT NULL)
    L1       — week × merchant_region × merchant_country × category × l1_name
               (l2_name NULL; l1_name IS NOT NULL)
    L2       — week × merchant_region × merchant_country × category × l1_name × l2_name
               (l2_name IS NOT NULL)

  Each level FULL OUTER JOINs impression + sales (+ category keys) then
  FULL OUTER JOINs listings on the level's join keys. Pre-aggregated merchant
  counts (COUNT DISTINCT upstream) are carried through — safe to SUM at the
  row's taxonomy grain; rolling up across category/L1/L2 double-counts.

  Extract window from view.sql left as query-time filter (not baked in):
    date(week) >= date '2023-02-13'

  week (Monday YYYY-MM-DD string) renamed to week_start (date) because
  MetricFlow reserves the identifier "week".

  Source catalog:
  semantic_layer/prompts/src/tableau/growth_ds/category_management/merchant_info__424b3c9f_a215_3b.json
#}

with imp as (
    select
        week,
        merchant_region,
        merchant_country,
        merchants_w_impressions
    from {{ ref('weekly_category_merchant_w_impression_overall') }}
),

sales as (
    select
        week,
        merchant_region,
        merchant_country,
        merchants_w_sales
    from {{ ref('weekly_category_merchant_w_sales_overall') }}
),

listings as (
    select
        week,
        merchant_region,
        merchant_country,
        merchants_w_listings
    from {{ ref('weekly_category_merchant_w_listings_overall') }}
),

temp_overall as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        a.merchants_w_impressions as imp_merchants_w_impressions,
        b.merchants_w_sales as merchants_w_sales
    from imp as a
    full outer join sales as b
        on a.week = b.week
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
),

overall_final as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        cast(null as varchar) as category,
        cast(null as varchar) as l1_name,
        cast(null as varchar) as l2_name,
        a.imp_merchants_w_impressions,
        a.merchants_w_sales,
        b.merchants_w_listings
    from temp_overall as a
    full outer join listings as b
        on a.week = b.week
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
),

imp_cat as (
    select
        week,
        merchant_region,
        merchant_country,
        category,
        merchants_w_impressions
    from {{ ref('weekly_category_merchant_w_impression_category') }}
),

sales_cat as (
    select
        week,
        merchant_region,
        merchant_country,
        category,
        merchants_w_sales
    from {{ ref('weekly_category_merchant_w_sales_category') }}
),

listings_cat as (
    select
        week,
        merchant_region,
        merchant_country,
        category,
        merchants_w_listings
    from {{ ref('weekly_category_merchant_w_listings_category') }}
),

temp_cat as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.category, b.category) as category,
        a.merchants_w_impressions as imp_merchants_w_impressions,
        b.merchants_w_sales as merchants_w_sales
    from imp_cat as a
    full outer join sales_cat as b
        on a.week = b.week
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.category = b.category
),

cat_final as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.category, b.category) as category,
        cast(null as varchar) as l1_name,
        cast(null as varchar) as l2_name,
        a.imp_merchants_w_impressions,
        a.merchants_w_sales,
        b.merchants_w_listings
    from temp_cat as a
    full outer join listings_cat as b
        on a.week = b.week
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.category = b.category
    where a.category is not null
),

imp_l1 as (
    select
        week,
        merchant_region,
        merchant_country,
        category,
        l1_name,
        merchants_w_impressions
    from {{ ref('weekly_category_merchant_w_impression_l1') }}
),

sales_l1 as (
    select
        week,
        merchant_region,
        merchant_country,
        category,
        l1_name,
        merchants_w_sales
    from {{ ref('weekly_category_merchant_w_sales_l1') }}
),

listings_l1 as (
    select
        week,
        merchant_region,
        merchant_country,
        l1_name,
        merchants_w_listings
    from {{ ref('weekly_category_merchant_w_listings_1') }}
),

temp_l1 as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.category, b.category) as category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        a.merchants_w_impressions as imp_merchants_w_impressions,
        b.merchants_w_sales as merchants_w_sales
    from imp_l1 as a
    full outer join sales_l1 as b
        on a.week = b.week
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.l1_name = b.l1_name
),

l1_final as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        a.category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        cast(null as varchar) as l2_name,
        a.imp_merchants_w_impressions,
        a.merchants_w_sales,
        b.merchants_w_listings
    from temp_l1 as a
    full outer join listings_l1 as b
        on a.week = b.week
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.l1_name = b.l1_name
    where a.l1_name is not null
),

imp_l2 as (
    select
        week,
        merchant_region,
        merchant_country,
        category,
        l1_name,
        l2_name,
        merchants_w_impressions
    from {{ ref('weekly_category_merchant_w_impression_l2') }}
),

sales_l2 as (
    select
        week,
        merchant_region,
        merchant_country,
        category,
        l1_name,
        l2_name,
        merchants_w_sales
    from {{ ref('weekly_category_merchant_w_sales_l2') }}
),

listings_l2 as (
    select
        week,
        merchant_region,
        merchant_country,
        l2_name,
        merchants_w_listings
    from {{ ref('weekly_category_merchant_w_listings_2') }}
),

temp_l2 as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        coalesce(a.category, b.category) as category,
        coalesce(a.l1_name, b.l1_name) as l1_name,
        coalesce(a.l2_name, b.l2_name) as l2_name,
        a.merchants_w_impressions as imp_merchants_w_impressions,
        b.merchants_w_sales as merchants_w_sales
    from imp_l2 as a
    full outer join sales_l2 as b
        on a.week = b.week
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.category = b.category
        and a.l1_name = b.l1_name
        and a.l2_name = b.l2_name
),

l2_final as (
    select
        coalesce(a.week, b.week) as week,
        coalesce(a.merchant_region, b.merchant_region) as merchant_region,
        coalesce(a.merchant_country, b.merchant_country) as merchant_country,
        a.category,
        a.l1_name,
        coalesce(a.l2_name, b.l2_name) as l2_name,
        a.imp_merchants_w_impressions,
        a.merchants_w_sales,
        b.merchants_w_listings
    from temp_l2 as a
    full outer join listings_l2 as b
        on a.week = b.week
        and a.merchant_region = b.merchant_region
        and a.merchant_country = b.merchant_country
        and a.l2_name = b.l2_name
    where a.l2_name is not null
),

main as (
    select * from overall_final
    union all
    select * from cat_final
    union all
    select * from l1_final
    union all
    select * from l2_final
)

select
    concat(
        coalesce(cast(cast(main.week as date) as varchar), ''),
        '|',
        coalesce(main.merchant_region, ''),
        '|',
        coalesce(main.merchant_country, ''),
        '|',
        coalesce(main.category, ''),
        '|',
        coalesce(main.l1_name, ''),
        '|',
        coalesce(main.l2_name, '')
    ) as merchant_info_row_id,

    cast(main.week as date) as week_start,
    main.merchant_region,
    main.merchant_country,
    main.category,
    main.l1_name,
    main.l2_name,
    main.imp_merchants_w_impressions,
    main.merchants_w_sales,
    main.merchants_w_listings
from main
