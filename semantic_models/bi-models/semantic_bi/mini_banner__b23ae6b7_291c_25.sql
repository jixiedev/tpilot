{{ config(materialized='view') }}

{#
  Tableau logical view: Merchandising / Merchandising Dashboard - New /
  Custom SQL Query (mini banner / collection tray).

  Grain: one row per (dt, client, country_code) with pre-aggregated
  Collection Tray distinct-user and event impression/click counts.
  Implements catalog view.sql over {{ ref('feed_tile_interactions_detail') }}.

  Business filters kept in the view:
    - module_type = 'Collection Tray'
    - module_field.campaign_id != 'bs_01' (excludes Keep Shopping campaign)

  Tableau extract window dt >= '2023-10-30' is left as a query-time filter.
  Commented collection_id select in view.sql is inactive and omitted.

  Catalog:
  semantic_layer/prompts/src/tableau/merchandising/merchandising_dashboard_new/mini_banner__b23ae6b7_291c_25.json
#}

select
    fti.client,
    fti.country_code,
    count(distinct fti.user_id) as num_user_impression,
    count(
        distinct case
            when fti.action = 'clicked' then fti.user_id
            else null
        end
    ) as num_user_click,
    sum(case when fti.action = 'impression' then 1 else 0 end) as num_impression,
    sum(case when fti.action = 'clicked' then 1 else 0 end) as num_click,
    fti.dt
from {{ ref('feed_tile_interactions_detail') }} as fti
where fti.module_type = 'Collection Tray'
    and cast(json_extract(fti.module_field, '$.campaign_id') as varchar) != 'bs_01'
group by
    fti.client,
    fti.country_code,
    fti.dt
