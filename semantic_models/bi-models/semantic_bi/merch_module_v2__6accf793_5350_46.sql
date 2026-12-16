{{ config(materialized='view') }}

{#
  Tableau logical view: Merchandising / Merchandising Dashboard - New /
  Custom SQL Query (merch_module_v2).

  Grain: one row per (dt, client, country_code, module, page) with
  pre-aggregated sums of impressions, clicks, a2c, gmv, revenue, orders,
  and quantity. Module labels are normalized (Product Tray / Tabbed Module /
  Collection Feed); country_code is uppercased. week_start is the Monday
  week trunc of dt (Tableau weekstart calculated field). Implements catalog
  view.sql over Hive ref merch_campaign_summary_v4.

  Catalog:
  semantic_layer/prompts/src/tableau/merchandising/merchandising_dashboard_new/merch_module_v2__6accf793_5350_46.json
#}

select
    mcs.dt,
    mcs.client,
    upper(mcs.country_code) as country_code,
    case
        when mcs.module in ('trending_favorites', 'product_tray', 'Product Tray')
            then 'Product Tray'
        when mcs.module in ('tabbed_module', 'Tabbed Module')
            then 'Tabbed Module'
        when mcs.module in ('merchpage_feed', 'feed_tile')
            then 'Collection Feed'
        else mcs.module
    end as module,
    mcs.page,
    cast(date_trunc('week', mcs.dt) as date) as week_start,
    sum(mcs.num_product_impression) as num_product_impression,
    sum(mcs.num_product_click) as num_product_click,
    sum(mcs.a2c) as a2c,
    sum(mcs.gmv) as gmv,
    sum(mcs.revenue) as revenue,
    sum(mcs.orders) as orders,
    sum(mcs.quantity) as quantity,
    current_timestamp as refresh_time
from {{ ref('merch_campaign_summary_v4') }} as mcs
group by 1, 2, 3, 4, 5, 6
