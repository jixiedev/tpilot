{{ config(materialized='view') }}

{#
  Tableau logical view: Growth DS / click_traffic_analysis / Custom SQL Query.

  Catalog view.sql:
    Aggregate bi.user_dt to daily channel-funnel user counts at
    dt × user_type × client × is_good_dau.
    Channel buckets: organic (num_user_touches = 0), performance ads,
    push noti, email, affiliate, SEO — each with click / inapp-click /
    a2c / buyer distinct user counts.

  Dimension transforms (matched to view.sql):
    user_type: Registered kept; else Guest
    client: ipadapp → iosapp
    is_good_dau: 'Good DAU' when num_a2c_actions + num_clicks > 0,
      else 'Not Good DAU' (string grain; not Hive numeric is_good_dau)

  Extract window from view.sql left as query-time:
    dt >= '2023-06-01'
  Commented filters in catalog SQL omitted (already inactive):
    user_type != 'unknown', client != 'unknown',
    client in ('androidapp','iosapp','mobileweb','web')
  ORDER BY omitted (presentation-only).

  Source catalog:
  semantic_layer/prompts/src/tableau/growth_ds/click_traffic_analysis/custom_sql_query_sweeper__b9f3170b_49de_89.json
#}

with daily_click_users_funnel as (
    select
        dt,
        case
            when user_type = 'Registered' then user_type
            else 'Guest'
        end as user_type,
        case
            when client = 'ipadapp' then 'iosapp'
            else client
        end as client,
        case
            when num_a2c_actions + num_clicks > 0 then 'Good DAU'
            else 'Not Good DAU'
        end as is_good_dau,
        count(
            distinct case
                when num_user_touches = 0 then user_id
            end
        ) as no_channel_aka_organic_click_users,
        count(
            distinct case
                when num_user_touches = 0 and num_clicks > 0 then user_id
            end
        ) as no_channel_aka_organic_inapp_click_users,
        count(
            distinct case
                when num_user_touches = 0 and num_a2c_actions > 0 then user_id
            end
        ) as no_channel_aka_organic_a2c_users,
        count(
            distinct case
                when num_user_touches = 0 and is_buyer = 1 then user_id
            end
        ) as no_channel_aka_organic_buyers,
        count(
            distinct case
                when performance_ad_click_volume > 0 then user_id
            end
        ) as perf_ads_click_users,
        count(
            distinct case
                when performance_ad_click_volume > 0 and num_clicks > 0
                    then user_id
            end
        ) as perf_ads_inapp_click_users,
        count(
            distinct case
                when performance_ad_click_volume > 0 and num_a2c_actions > 0
                    then user_id
            end
        ) as perf_ads_a2c_users,
        count(
            distinct case
                when performance_ad_click_volume > 0 and is_buyer = 1
                    then user_id
            end
        ) as perf_ads_buyers,
        count(
            distinct case
                when noti_click_volume > 0 then user_id
            end
        ) as noti_click_users,
        count(
            distinct case
                when noti_click_volume > 0 and num_clicks > 0 then user_id
            end
        ) as noti_inapp_click_users,
        count(
            distinct case
                when noti_click_volume > 0 and num_a2c_actions > 0
                    then user_id
            end
        ) as noti_a2c_users,
        count(
            distinct case
                when noti_click_volume > 0 and is_buyer = 1 then user_id
            end
        ) as noti_buyers,
        count(
            distinct case
                when email_click_volume > 0 then user_id
            end
        ) as email_click_users,
        count(
            distinct case
                when email_click_volume > 0 and num_clicks > 0 then user_id
            end
        ) as email_inapp_click_users,
        count(
            distinct case
                when email_click_volume > 0 and num_a2c_actions > 0
                    then user_id
            end
        ) as email_a2c_users,
        count(
            distinct case
                when email_click_volume > 0 and is_buyer = 1 then user_id
            end
        ) as email_buyers,
        count(
            distinct case
                when affiliate_click_volume > 0 then user_id
            end
        ) as affiliate_click_users,
        count(
            distinct case
                when affiliate_click_volume > 0 and num_clicks > 0
                    then user_id
            end
        ) as affiliate_inapp_click_users,
        count(
            distinct case
                when affiliate_click_volume > 0 and num_a2c_actions > 0
                    then user_id
            end
        ) as affiliate_a2c_users,
        count(
            distinct case
                when affiliate_click_volume > 0 and is_buyer = 1 then user_id
            end
        ) as affiliate_buyers,
        count(
            distinct case
                when seo_click_volume > 0 then user_id
            end
        ) as seo_click_users,
        count(
            distinct case
                when seo_click_volume > 0 and num_clicks > 0 then user_id
            end
        ) as seo_inapp_click_users,
        count(
            distinct case
                when seo_click_volume > 0 and num_a2c_actions > 0
                    then user_id
            end
        ) as seo_a2c_users,
        count(
            distinct case
                when seo_click_volume > 0 and is_buyer = 1 then user_id
            end
        ) as seo_buyers
    from {{ ref('user_dt') }}
    group by 1, 2, 3, 4
)

select
    dt,
    user_type,
    client,
    is_good_dau,
    no_channel_aka_organic_click_users,
    no_channel_aka_organic_inapp_click_users,
    no_channel_aka_organic_a2c_users,
    no_channel_aka_organic_buyers,
    perf_ads_click_users,
    perf_ads_inapp_click_users,
    perf_ads_a2c_users,
    perf_ads_buyers,
    noti_click_users,
    noti_inapp_click_users,
    noti_a2c_users,
    noti_buyers,
    email_click_users,
    email_inapp_click_users,
    email_a2c_users,
    email_buyers,
    affiliate_click_users,
    affiliate_inapp_click_users,
    affiliate_a2c_users,
    affiliate_buyers,
    seo_click_users,
    seo_inapp_click_users,
    seo_a2c_users,
    seo_buyers
from daily_click_users_funnel
