{{ config(materialized='view') }}

{#
  Tableau Custom SQL — Consumer Data / Search Main Dash / Custom SQL Query.
  Grain: one row per (query, country, gender, dt) from
  search.daily_search_query_performance (same as Hive wrapper).
  Column aliases match the Tableau view (cs_impressions_per,
  impressions_per_se). The Custom SQL 180-day lookback
  (dt >= Pacific today - 180 days) is left as a query-time filter.
#}

select
    dsqp.buyers as buyers,
    dsqp.conversion_rate as conversion_rate,
    dsqp.country as country,
    dsqp.cs_impressions as cs_impressions,
    dsqp.cs_impressions_per_search as cs_impressions_per,
    dsqp.dt as dt,
    dsqp.first_page_gmv as first_page_gmv,
    dsqp.gender as gender,
    dsqp.gmv as gmv,
    dsqp.gmv_per_search as gmv_per_search,
    dsqp.impressions as impressions,
    dsqp.impressions_per_search as impressions_per_se,
    dsqp.query as query,
    dsqp.search_scrolls as search_scrolls,
    dsqp.searchers as searchers,
    dsqp.searches as searches,
    dsqp.time as time,
    dsqp.total_quantity as total_quantity
from {{ ref('daily_search_query_performance') }} as dsqp
