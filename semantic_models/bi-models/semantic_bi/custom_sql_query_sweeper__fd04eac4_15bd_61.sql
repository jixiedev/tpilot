{{ config(materialized='view') }}

{#
  Tableau logical view: Consumer Data / Temporary Bot User Analysis /
  Custom SQL Query.

  Catalog view.sql:
    1) dau_users — distinct attribution attrs from mde.daily_user_attribution
    2) bot_users — dt × user_id × likely_bot_v1 from risk_datamart.likely_bot_users
    3) daily — LEFT JOIN bots on user_id + dt; group by dt × attribution /
       bot / good-dau dims with count(distinct user_id) measures
    4) averages — drop dt and round(avg(daily measures), 0) across days

  This model keeps the finer daily grain (step 3) so MetricFlow can
  filter/group by dt and reproduce day-level rollups. The catalog's
  final averages collapse is query-time via avg_* derived metrics
  (sum / count_distinct(dt_key)); round(..., 0) is not applied.

  Extract / lookback window from view.sql left as query-time:
    dt >= '2023-08-02' on both daily_user_attribution and likely_bot_users

  Tableau parameter-driven Selected Column / Row Dimension fields are
  query-time group-by only (see YAML meta).

  Source catalog:
  semantic_layer/prompts/src/tableau/consumer_data/temporary_bot_user_analysis/custom_sql_query_sweeper__fd04eac4_15bd_61.json
#}

with dau_users as (
    select
        dt,
        user_id,
        user_type,
        touch_event,
        channel,
        campaign_id,
        client,
        is_buyer,
        num_a2c_actions,
        num_clicks,
        country_code
    from {{ ref('daily_user_attribution') }}
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
),

bot_users as (
    select
        dt,
        user_id,
        user_type,
        likely_bot_v1
    from {{ ref('likely_bot_users') }}
),

daily as (
    select
        a.dt,
        a.touch_event,
        a.channel,
        a.client,
        a.country_code,
        a.campaign_id,
        case
            when a.user_type = 'Registered' then 'Reg User'
            else 'Guest'
        end as user_type,
        case
            when b.likely_bot_v1 is null or b.likely_bot_v1 = 0 then 'Human'
            else 'Bot'
        end as is_bot,
        case
            when a.num_clicks > 0 or a.num_a2c_actions > 0 then 'Good DAU'
            else 'Not Good DAU'
        end as is_good_dau,
        count(distinct a.user_id) as dau,
        count(distinct case when a.num_a2c_actions > 0 then a.user_id end) as a2c_users,
        count(distinct case when a.is_buyer = 1 then a.user_id end) as buyers,
        count(distinct case when a.num_clicks > 0 then a.user_id end) as click_users
    from dau_users as a
    left join bot_users as b
        on a.user_id = b.user_id
        and a.dt = b.dt
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9
)

select
    dt,
    cast(dt as varchar) as dt_key,
    touch_event,
    channel,
    campaign_id,
    client,
    country_code,
    user_type,
    is_bot,
    is_good_dau,
    dau,
    a2c_users,
    buyers,
    click_users
from daily
