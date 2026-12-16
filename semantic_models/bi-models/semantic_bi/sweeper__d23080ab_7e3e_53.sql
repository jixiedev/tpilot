{{ config(materialized='view') }}

{#
  Tableau logical view: WBR / Funnel Metrics By Dimension / Custom SQL Query.

  Grain: same as mde.daily_attribution (lifecycle × client × country_code ×
  mega_region × region × subregion × locale × touch_event × channel ×
  campaign_id × user_type × dt), plus derived country (focus vs ROW) and
  paid_acquisition. Catalog view.sql is select * plus country CASE from
  mde.daily_attribution.

  Extract window left as query-time filters:
    date(dt) > date_trunc('week', date_add('day', -100, current_date))
    date(dt) < date_trunc('week', current_date)

  Catalog week (DATETRUNC week Monday) exposed as week_start (MetricFlow
  reserves time-grain names). Dimension parameter switch is query-time only.

  Source catalog:
  semantic_layer/prompts/src/tableau/wbr/funnel_metrics_by_dimension/sweeper__d23080ab_7e3e_53.json
#}

select
    da.attribution_grain_id,
    da.lifecycle,
    da.client,
    da.country_code,
    case
        when da.country_code in (
            'US', 'FR', 'GB', 'IT', 'AU', 'CA', 'DE', 'BR', 'JP', 'CH', 'NL', 'ES'
        ) then da.country_code
        else 'ROW'
    end as country,
    da.mega_region,
    da.region,
    da.subregion,
    da.locale,
    da.touch_event,
    case
        when da.touch_event in ('Engage_Ads', 'Install_Ads') then 'Paid'
        else 'Unpaid'
    end as paid_acquisition,
    da.channel,
    da.campaign_id,
    da.user_type,
    da.dt,
    cast(date_trunc('week', da.dt) as date) as week_start,
    da.num_dau,
    da.num_users_w_impressions,
    da.num_users_w_clicks,
    da.num_users_w_wishlists,
    da.num_users_w_a2c_actions,
    da.num_users_w_cart_impressions,
    da.num_users_w_search_impressions,
    da.num_buyers,
    da.gmv,
    da.revenue,
    da.num_txn,
    da.num_order
from {{ ref('daily_attribution') }} as da
