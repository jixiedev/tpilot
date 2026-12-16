{{ config(materialized='view') }}

{#
  Logical Tableau view — Supply Data / Weekly Exec Business Review /
  Custom SQL Query (new_previous_week_top_listing).

  Grain matches catalog view.sql: one row per top-listing product from
  supply.weekly_top_product_second_week_performance, enriched with
  ancestor taxonomy category_path (left_category) and product image_url.

  Joins (all LEFT):
    weekly_top_product_second_week_performance.product_id
      → latest_listing_category_predictions.listing_id
      → wish_product_categories (taxonomy1) on category_id = id
      → wish_product_categories (taxonomy2) on taxonomy1.ancestor_id = id
    left_category = taxonomy2.category_path

  The view.sql CTE filter `dt in (select max(dt) ...)` is left as a
  query-time filter on `dt` (latest-cohort extract window).

  Source catalog:
  semantic_layer/prompts/src/tableau/supply_data/weekly_exec_business_review/new_previous_week_top_listing__1af67f10_a9ff_33.json
#}

select
    t1.product_id,
    t1.merchant_id,
    t1.url,
    t1.merchant_name,
    t1.dt,
    t1.second_week_dt,
    t1.mid_created_date,
    t1.gmv,
    t1.orders,
    t1.quantity,
    t1.unique_buyer,
    t1.impressions,
    t1.clicks,
    t1.add_to_carts,
    t1.second_week_gmv,
    t1.second_week_orders,
    t1.second_week_quantity,
    t1.second_week_unique_buyer,
    t1.second_week_impressions,
    t1.second_week_clicks,
    t1.second_week_add_to_carts,
    t1.mqs,
    t1.wss_tier,
    t1.second_week_mqs,
    t1.second_week_wss_tier,
    t1.suspected_country,
    taxonomy2.category_path as left_category,
    concat(
        'https://contestimg.wish.com/api/webimage/',
        t1.product_id,
        '-original.jpg'
    ) as image_url
from {{ ref('weekly_top_product_second_week_performance') }} as t1
left join {{ ref('latest_listing_category_predictions') }} as pred
    on pred.listing_id = t1.product_id
left join {{ ref('wish_product_categories') }} as taxonomy1
    on pred.category_id = taxonomy1.id
left join {{ ref('wish_product_categories') }} as taxonomy2
    on taxonomy1.ancestor_id = taxonomy2.id
