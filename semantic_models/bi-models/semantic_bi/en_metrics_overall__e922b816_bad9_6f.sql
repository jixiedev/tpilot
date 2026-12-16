{{ config(materialized='view') }}

{#
  Tableau logical view: Campaigns / Campaign Main Dash / Custom SQL Query.
  Implements catalog view.sql over campaigns_pt.campaign_main_dashboard via ref().

  Grain: kept at Hive grain (includes message_name) so MetricFlow can reproduce
  the Custom SQL GROUP BY (which drops message_name) via query-time rollup.
  view.sql sums funnel / commerce measures after grouping by attribution_date,
  country, device_type, dt, message_category, message_type, region, sent_date,
  type, user_lifecycle_stage.

  Catalog Attribution Window = datediff(day, sent_date, attribution_date)
  (Tableau formula). Catalog bound_formulas that say IF (sent_date) = 1|2 are
  mis-bound; they mean Attribution Window = 1|2. Exposed as attribution_window
  (alias of Hive attribution_horizon_days).

  Client and Last Saturday are Tableau calculated dimensions added here.
  Last Saturday uses Sunday week-start (to match Tableau "Last Saturday"
  labeling); Trino date_trunc('week') is Monday-start and is not used alone.
#}

select
    cmd.campaign_main_dashboard_id,

    cmd.attribution_date,
    cmd.country,
    cmd.device_type,
    cmd.dt,
    cmd.message_category,
    cmd.message_type,
    cmd.message_name,
    cmd.region,
    cmd.sent_date,
    cmd.type,
    cmd.user_lifecycle_stage,

    cmd.attribution_horizon_days as attribution_window,

    case
        when cmd.device_type in ('iosapp', 'ipadapp') then 'iosapp'
        when cmd.device_type = 'androidapp' then 'androidapp'
        when cmd.device_type = 'Unknown' then 'unknown'
        else 'other'
    end as client,

    date_add(
        'day',
        -1,
        date_add(
            'day',
            -mod(day_of_week(cmd.sent_date), 7),
            cmd.sent_date
        )
    ) as last_saturday,

    cmd.users,
    cmd.sents,
    cmd.opens,
    cmd.clicks,
    cmd.a2c,
    cmd.buyers,
    cmd.transactions,
    cmd.orders,
    cmd.attributed_gmv,
    cmd.attributed_revenue,
    cmd.uninstalls,
    cmd.unsubscribes

from {{ ref('campaign_main_dashboard') }} as cmd
