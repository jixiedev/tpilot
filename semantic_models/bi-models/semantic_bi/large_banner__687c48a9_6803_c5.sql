{{ config(materialized='view') }}

{#
  Tableau logical view: Merchandising / Merchandising Dashboard - New /
  Custom SQL Query (large banner).

  Grain: one row per (dt, client, country_code) with pre-aggregated
  new_top_promo_banner impression and click counts. Implements catalog
  view.sql over {{ ref('homepage_actions') }}.

  Action / module filters define the statistical object (top promo banner
  impressions and core-module clicks) and are kept in the view. The
  Tableau extract window dt >= '2024-01-01' is left as a query-time filter.

  Catalog:
  semantic_layer/prompts/src/tableau/merchandising/merchandising_dashboard_new/large_banner__687c48a9_6803_c5.json
#}

select
    ha.dt,
    ha._client as client,
    ha._country_code as country_code,
    sum(
        case
            when ha.action = 'impress_top_promo_banner_item'
                and ha.module = 'new_top_promo_banner'
            then 1
            else 0
        end
    ) as amt_banner_impression,
    sum(
        case
            when ha.action = 'click_homepage_module'
                and ha.module_click_type = 'click_on_core_module'
                and ha.module = 'new_top_promo_banner'
            then 1
            else 0
        end
    ) as amt_banner_click
from {{ ref('homepage_actions') }} as ha
where
    (
        (
            ha.action = 'impress_top_promo_banner_item'
            and ha.module = 'new_top_promo_banner'
        )
        or (
            ha.action = 'click_homepage_module'
            and ha.module_click_type = 'click_on_core_module'
            and ha.module = 'new_top_promo_banner'
        )
    )
group by 1, 2, 3
