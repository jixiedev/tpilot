{{ config(materialized='view') }}

{#
  Tableau logical view: Merchandising / Merchandising Dashboard - New /
  Custom SQL Query (merch_vs_platform).

  Grain: one row per dt with pre-aggregated merch module metrics, platform
  impression/click, platform GMV/orders, homepage impression/click, and
  MFP GMV. Implements catalog view.sql over Hive refs:
    merch_campaign_summary_v4, feed_tile_interactions_detail,
    fct_transaction_variations, mfp_pid_gmv.

  Extract windows dt >= '2023-08-01' on platform_imp / platform_gmv /
  homepage_imp left as query-time filters.

  Catalog:
  semantic_layer/prompts/src/tableau/merchandising/merchandising_dashboard_new/merch_vs_platform__83a57bda_e4f1_e3.json
#}

with merch_module_metrics as (
    select
        mcs.dt,
        sum(mcs.num_product_impression) as merch_impression,
        sum(mcs.num_product_click) as merch_click,
        sum(mcs.a2c) as merch_a2c,
        sum(mcs.gmv) as merch_gmv,
        sum(mcs.orders) as merch_orders,
        sum(
            case
                when mcs.module in ('tabbed_module', 'Tabbed Module')
                    then mcs.num_product_impression
                else 0
            end
        ) as tabbed_module_impression,
        sum(
            case
                when mcs.module in ('tabbed_module', 'Tabbed Module')
                    then mcs.num_product_click
                else 0
            end
        ) as tabbed_module_click,
        sum(
            case
                when mcs.module in ('tabbed_module', 'Tabbed Module')
                    then mcs.a2c
                else 0
            end
        ) as tabbed_module_a2c,
        sum(
            case
                when mcs.module in ('tabbed_module', 'Tabbed Module')
                    then mcs.gmv
                else 0
            end
        ) as tabbed_module_gmv,
        sum(
            case
                when mcs.module in ('tabbed_module', 'Tabbed Module')
                    then mcs.orders
                else 0
            end
        ) as tabbed_module_orders,
        sum(
            case
                when mcs.module in (
                    'trending_favorites', 'product_tray', 'Product Tray'
                )
                    then mcs.num_product_impression
                else 0
            end
        ) as product_tray_impression,
        sum(
            case
                when mcs.module in (
                    'trending_favorites', 'product_tray', 'Product Tray'
                )
                    then mcs.num_product_click
                else 0
            end
        ) as product_tray_click,
        sum(
            case
                when mcs.module in (
                    'trending_favorites', 'product_tray', 'Product Tray'
                )
                    then mcs.a2c
                else 0
            end
        ) as product_tray_a2c,
        sum(
            case
                when mcs.module in (
                    'trending_favorites', 'product_tray', 'Product Tray'
                )
                    then mcs.gmv
                else 0
            end
        ) as product_tray_gmv,
        sum(
            case
                when mcs.module in (
                    'trending_favorites', 'product_tray', 'Product Tray'
                )
                    then mcs.orders
                else 0
            end
        ) as product_tray_orders,
        sum(
            case
                when mcs.module = 'new_top_promo_banner'
                    then mcs.num_product_impression
                else 0
            end
        ) as banner_impression,
        sum(
            case
                when mcs.module = 'new_top_promo_banner'
                    then mcs.num_product_click
                else 0
            end
        ) as banner_click,
        sum(
            case
                when mcs.module = 'new_top_promo_banner'
                    then mcs.a2c
                else 0
            end
        ) as banner_a2c,
        sum(
            case
                when mcs.module = 'new_top_promo_banner'
                    then mcs.gmv
                else 0
            end
        ) as banner_gmv,
        sum(
            case
                when mcs.module = 'new_top_promo_banner'
                    then mcs.orders
                else 0
            end
        ) as banner_orders,
        sum(
            case
                when mcs.module in ('merchpage_feed', 'feed_tile')
                    then mcs.num_product_impression
                else 0
            end
        ) as merchpage_feed_impression,
        sum(
            case
                when mcs.module in ('merchpage_feed', 'feed_tile')
                    then mcs.num_product_click
                else 0
            end
        ) as merchpage_feed_click,
        sum(
            case
                when mcs.module in ('merchpage_feed', 'feed_tile')
                    then mcs.a2c
                else 0
            end
        ) as merchpage_feed_a2c,
        sum(
            case
                when mcs.module in ('merchpage_feed', 'feed_tile')
                    then mcs.gmv
                else 0
            end
        ) as merchpage_feed_gmv,
        sum(
            case
                when mcs.module in ('merchpage_feed', 'feed_tile')
                    then mcs.orders
                else 0
            end
        ) as merchpage_feed_orders,
        sum(
            case
                when mcs.module = 'top_nav_icon'
                    then mcs.num_product_impression
                else 0
            end
        ) as category_top_nav_icon_impression,
        sum(
            case
                when mcs.module = 'top_nav_icon'
                    then mcs.num_product_click
                else 0
            end
        ) as category_top_nav_icon_click,
        sum(
            case
                when mcs.module = 'top_nav_icon'
                    then mcs.a2c
                else 0
            end
        ) as category_top_nav_icon_a2c,
        sum(
            case
                when mcs.module = 'top_nav_icon'
                    then mcs.gmv
                else 0
            end
        ) as category_top_nav_icon_gmv,
        sum(
            case
                when mcs.module = 'top_nav_icon'
                    then mcs.orders
                else 0
            end
        ) as category_top_nav_icon_orders
    from {{ ref('merch_campaign_summary_v4') }} as mcs
    group by 1
),

platform_imp as (
    select
        fti.dt,
        sum(
            case when fti.action in ('impression') then 1 else 0 end
        ) as platform_impression,
        sum(
            case when fti.action = 'clicked' then 1 else 0 end
        ) as platform_click
    from {{ ref('feed_tile_interactions_detail') }} as fti
    where fti.module_id not in ('4', '6')
        and (
            fti.is_temporary_user = 'false'
            or fti.is_temporary_user is null
        )
        and (
            fti.likely_bot = 'false'
            or fti.likely_bot is null
        )
    group by 1
),

platform_gmv as (
    select
        txn.dt,
        sum(txn.gmv_variation) as platform_gmv,
        count(distinct txn.order_id) as platform_orders
    from {{ ref('fct_transaction_variations') }} as txn
    group by 1
),

homepage_imp as (
    select
        fti.dt,
        sum(
            case when fti.action in ('impression') then 1 else 0 end
        ) as homepage_impression,
        sum(
            case when fti.action = 'clicked' then 1 else 0 end
        ) as homepage_click
    from {{ ref('feed_tile_interactions_detail') }} as fti
    where fti.module_id not in ('4', '6')
        and fti.page_type = 'Home'
        and (
            fti.is_temporary_user = 'false'
            or fti.is_temporary_user is null
        )
        and (
            fti.likely_bot = 'false'
            or fti.likely_bot is null
        )
    group by 1
),

mfp_gmv as (
    select
        mfp.dt,
        sum(mfp.gmv) as gmv
    from {{ ref('mfp_pid_gmv') }} as mfp
    group by 1
)

select
    a.dt,
    a.merch_impression,
    a.merch_click,
    a.merch_a2c,
    a.merch_gmv,
    a.merch_orders,
    a.tabbed_module_impression,
    a.tabbed_module_click,
    a.tabbed_module_a2c,
    a.tabbed_module_gmv,
    a.tabbed_module_orders,
    a.product_tray_impression,
    a.product_tray_click,
    a.product_tray_a2c,
    a.product_tray_gmv,
    a.product_tray_orders,
    a.banner_impression,
    a.banner_click,
    a.banner_a2c,
    a.banner_gmv,
    a.banner_orders,
    a.merchpage_feed_impression,
    a.merchpage_feed_click,
    a.merchpage_feed_a2c,
    a.merchpage_feed_gmv,
    a.merchpage_feed_orders,
    a.category_top_nav_icon_impression,
    a.category_top_nav_icon_click,
    a.category_top_nav_icon_a2c,
    a.category_top_nav_icon_gmv,
    a.category_top_nav_icon_orders,
    b.platform_impression,
    b.platform_click,
    c.platform_gmv,
    c.platform_orders,
    d.homepage_impression,
    d.homepage_click,
    e.gmv as mfp_gmv
from merch_module_metrics as a
left join platform_imp as b
    on a.dt = b.dt
left join platform_gmv as c
    on a.dt = c.dt
left join homepage_imp as d
    on a.dt = d.dt
left join mfp_gmv as e
    on a.dt = e.dt
