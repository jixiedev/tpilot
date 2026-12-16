{{ config(materialized='view') }}

{#
  Tableau logical view: mde.ads_performance All / Custom SQL Query.
  Grain: one row per dt × touch_event × channel × campaign_id × country_code
  (same as Hive mde.ads_performance / ads_performance wrapper).
  Implements catalog view.sql (`SELECT * FROM hive.mde.ads_performance`) over
  the Hive physical model via ref(); columns listed explicitly (no SELECT *).
  No joins, filters, or extract windows in view.sql.

  Catalog:
  semantic_layer/prompts/src/tableau/unknown/mde_ads_performance_all/mde_ads_performance_all__f09aa270_e5f9_d7.json
#}

select
    concat(
        cast(ap.dt as varchar),
        '|',
        coalesce(ap.touch_event, ''),
        '|',
        coalesce(ap.channel, ''),
        '|',
        coalesce(ap.campaign_id, ''),
        '|',
        coalesce(ap.country_code, '')
    ) as mde_ads_performance_all_id,

    ap.dt,
    ap.touch_event,
    ap.channel,
    ap.campaign_id,
    ap.campaign_name,
    ap.account_name,
    ap.country_code,
    ap.country_name,
    ap.subregion,
    ap.region,
    ap.mega_region,
    ap.platform,
    ap.bid_type,
    ap.user_target,
    ap.objective,
    ap.reported_lifecycle,

    ap.spend,
    ap.num_marketing_clicks,
    ap.num_dau,
    ap.num_buyers,
    ap.num_order,
    ap.num_txn,
    ap.gmv,
    ap.revenue,
    ap.net_profit,
    ap.reported_impressions,
    ap.reported_clicks,
    ap.reported_installs,

    ap.registered_clicks,
    ap.registered_dau,
    ap.guest_clicks,
    ap.guest_dau,

    ap.new_clicks,
    ap.new_dau,
    ap.new_buyers,
    ap.new_gmv,
    ap.retained_clicks,
    ap.retained_dau,
    ap.retained_buyers,
    ap.retained_gmv,
    ap.resurrected_clicks,
    ap.resurrected_dau,
    ap.resurrected_buyers,
    ap.resurrected_gmv,

    ap.android_clicks,
    ap.android_dau,
    ap.android_buyers,
    ap.android_gmv,
    ap.ios_clicks,
    ap.ios_dau,
    ap.ios_buyers,
    ap.ios_gmv,
    ap.mobileweb_clicks,
    ap.mobileweb_dau,
    ap.mobileweb_buyers,
    ap.mobileweb_gmv,
    ap.web_clicks,
    ap.web_dau,
    ap.web_buyers,
    ap.web_gmv

from {{ ref('ads_performance') }} as ap
