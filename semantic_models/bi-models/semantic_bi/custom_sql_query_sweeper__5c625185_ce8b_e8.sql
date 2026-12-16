{{ config(materialized='view') }}

{#
  Tableau logical view: Consumer Data / ad_log_journey_investigator /
  Custom SQL Query.

  Grain: one row per (dt, client, user_type, is_wad_campaign, campaign_type,
  campaign_id) with pre-aggregated distinct ad-click user funnel counts
  (FTI presence / landing / WAD page, requests presence, collection events).

  Implements catalog view.sql over Hive refs:
    sweeper_pt__realtime_external_ad_clicks  (adclicks base)
    LEFT JOIN feed_tile_interactions         (FTI user-day flags)
    LEFT JOIN fct_dau_w_bots                 (user_type from DAU)
    LEFT JOIN sweeper_pt__requests           (collection-event flags)
    LEFT JOIN dim_wad_campaigns              (WAD allowlist)
    LEFT JOIN dim_campaign_lookup_temp       (spreadsheet campaign type)

  Extract windows dt >= '2023-09-21' on every CTE are left as query-time
  filters (not baked). campaign_id uses the Hive wrapper's pre-extracted
  coalesce(json campaign_id, json c, from_ad) — equivalent to view.sql's
  json_extract_scalar coalesce.

  Catalog:
  semantic_layer/prompts/src/tableau/consumer_data/ad_log_journey_investigator/custom_sql_query_sweeper__5c625185_ce8b_e8.json
#}

with adclicks as (
    select
        ac.dt,
        ac.campaign_id,
        ac._client as client,
        ac.uid as user_id
    from {{ ref('sweeper_pt__realtime_external_ad_clicks') }} as ac
    where ac.uid is not null
    group by 1, 2, 3, 4
),

fti as (
    select
        f.dt,
        f._uid as user_id,
        max(case when f.page_id like '%17%' then 1 else 0 end) as user_saw_landing_page,
        max(case when f.page_id like '%19%' then 1 else 0 end) as user_saw_wad_page
    from {{ ref('feed_tile_interactions') }} as f
    group by 1, 2
),

impression_users as (
    select
        d.dt,
        d.user_id,
        d.user_type,
        max(case when d.num_impressions > 0 then 1 else 0 end) as user_had_impression
    from {{ ref('fct_dau_w_bots') }} as d
    where d.num_impressions > 0
    group by 1, 2, 3
),

collection_logging_users as (
    select
        r.dt,
        r._uid as user_id,
        max(case when r._tid in (31413, 31414) then 1 else 0 end) as user_had_collection_event
    from {{ ref('sweeper_pt__requests') }} as r
    group by 1, 2
)

select
    concat(
        cast(a.dt as varchar),
        '|',
        coalesce(a.client, ''),
        '|',
        coalesce(coalesce(c.user_type, 'Not in DAU Table'), ''),
        '|',
        case when d.campaign_id is not null then 'WAD Campaign' else 'Not WAD Campaign' end,
        '|',
        coalesce(coalesce(e.type, 'Not in Campaign Type Spreadsheet'), ''),
        '|',
        coalesce(a.campaign_id, '')
    ) as ad_log_journey_id,

    a.dt,
    a.client,
    coalesce(c.user_type, 'Not in DAU Table') as user_type,
    case
        when d.campaign_id is not null then 'WAD Campaign'
        else 'Not WAD Campaign'
    end as is_wad_campaign,
    coalesce(e.type, 'Not in Campaign Type Spreadsheet') as campaign_type,
    a.campaign_id,

    count(distinct a.user_id) as total_ad_click_users,
    count(distinct case when b.user_id is not null then b.user_id end) as users_in_feed_tile_interactions,
    count(distinct case when b.user_saw_landing_page = 1 then b.user_id end) as fti_adlanding_users,
    count(distinct case when b.user_saw_wad_page = 1 then b.user_id end) as fti_wad_page_users,
    count(distinct case when f.user_id is not null then a.user_id end) as requests_users,
    count(distinct case when f.user_had_collection_event = 1 then a.user_id end) as collection_event_users

from adclicks as a
left join fti as b
    on a.user_id = b.user_id
   and a.dt = b.dt
left join impression_users as c
    on a.user_id = c.user_id
   and a.dt = c.dt
left join collection_logging_users as f
    on f.user_id = a.user_id
   and f.dt = a.dt
left join {{ ref('dim_wad_campaigns') }} as d
    on a.campaign_id = d.campaign_id
left join {{ ref('dim_campaign_lookup_temp') }} as e
    on a.campaign_id = cast(e.campaign_id as varchar)
group by 1, 2, 3, 4, 5, 6, 7
