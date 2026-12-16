{{ config(materialized='view') }}

{#
  Tableau logical view: Campaigns / E/N Daily Scheduled Volume vs. Sent Volume /
  Custom SQL Query.

  Implements catalog view.sql as a pre-aggregated union of daily schedule /
  send / engagement counts over Hive sweeper_pt wrappers.

  Grain: one row per (dt, source) with pre-aggregated users and campaigns.
  Sources:
    schedules     — approx_distinct(user_id), count(*) from convey_schedule
    emails_sent   — count(distinct user_id), count(*) from emails
    pushes_sent   — count(distinct user_id), count(*) from push_noti_sent
    email_clicks  — count(distinct user_id), count(distinct user_id||campaign_id)
                    from email_click
    email_opens   — count(distinct user_id), count(distinct user_id||campaign_id)
                    from email_open
    push_clicks   — count(distinct user_id), count(distinct user_id||campaign_id)
                    from push_notification

  Catalog extract windows (current_date - 35d .. -1d, and the five weekly
  schedule slices that together cover the same range) are left as query-time
  filters — not baked into this view.

  sent_day is the catalog "Sent Day" calculated dimension:
    schedules -> dt + 1 day; else dt.

  Source catalog:
  semantic_layer/prompts/src/tableau/campaigns/e_n_daily_scheduled_volume_vs_sent_volume/en_campaign_schedules_sends__f905764e_8562_5c.json
#}

select
    dt,
    source,
    case
        when source = 'schedules' then date_add('day', 1, dt)
        else dt
    end as sent_day,
    users,
    campaigns
from (
    select
        dt,
        'schedules' as source,
        approx_distinct(user_id) as users,
        count(*) as campaigns
    from {{ ref('convey_schedule') }}
    group by 1

    union all

    select
        dt,
        'emails_sent' as source,
        count(distinct user_id) as users,
        count(*) as campaigns
    from {{ ref('emails') }}
    group by 1

    union all

    select
        dt,
        'pushes_sent' as source,
        count(distinct user_id) as users,
        count(*) as campaigns
    from {{ ref('sweeper_pt__push_noti_sent') }}
    group by 1

    union all

    select
        dt,
        'email_clicks' as source,
        count(distinct user_id) as users,
        count(distinct user_id || campaign_id) as campaigns
    from {{ ref('email_click') }}
    group by 1

    union all

    select
        dt,
        'email_opens' as source,
        count(distinct user_id) as users,
        count(distinct user_id || campaign_id) as campaigns
    from {{ ref('email_open') }}
    group by 1

    union all

    select
        dt,
        'push_clicks' as source,
        count(distinct user_id) as users,
        count(distinct user_id || campaign_id) as campaigns
    from {{ ref('push_notification') }}
    group by 1
) as en_daily
