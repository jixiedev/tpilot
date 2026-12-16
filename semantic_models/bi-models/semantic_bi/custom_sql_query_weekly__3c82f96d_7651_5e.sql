{{ config(materialized='view') }}

{#
  Tableau logical view: Campaigns / Campaign WBR Dash / Custom SQL Query.
  Implements catalog view.sql over Hive refs.

  Grain: one row per week_start × type × category × country × device_type ×
  user_lifecycle_stage (with region from dim_region_country).

  users CTE: weekly distinct-user reach from growth_en_wbr_weekly_062822_new
  (dt is already week-start).
  engagement / gmv CTEs: weekly rollups from campaign_main_dashboard at 24h
  attribution (attribution_date = sent_date + 1 day).
  metrics: INNER join of the three on the grain keys; LEFT JOIN region lookup.

  Extract window sent_date/dt >= '2022-05-16' is query-time (not baked in).
  Column aliased week_start (MetricFlow reserves `week`); label remains Week.
#}

with users as (
    select
        cast(wbr.dt as date) as week_start,
        wbr.type,
        wbr.category,
        wbr.country,
        wbr.device_type,
        wbr.user_lifecycle_stage,
        wbr.users
    from {{ ref('growth_en_wbr_weekly_062822_new') }} as wbr
),

engagement as (
    select
        date_trunc('week', cast(cmd.sent_date as date)) as week_start,
        cmd.type,
        case
            when cmd.message_category = 'Transactional' then 'Transactional'
            else 'Marketing'
        end as category,
        cmd.country,
        cmd.device_type,
        cmd.user_lifecycle_stage,
        sum(cmd.sents) as sents,
        sum(cmd.opens) as opens,
        sum(cmd.opens) / cast(sum(cmd.sents) as double) as open_rate,
        sum(cmd.clicks) as clicks,
        sum(cmd.clicks) / cast(sum(cmd.sents) as double) as ctr,
        sum(cmd.uninstalls) as uninstalls,
        sum(cmd.unsubscribes) as unsubscribes
    from {{ ref('campaign_main_dashboard') }} as cmd
    where cast(cmd.attribution_date as date)
        = date_add('day', 1, cast(cmd.sent_date as date))
    group by 1, 2, 3, 4, 5, 6
),

gmv as (
    select
        date_trunc('week', cast(cmd.sent_date as date)) as week_start,
        cmd.type,
        case
            when cmd.message_category = 'Transactional' then 'Transactional'
            else 'Marketing'
        end as category,
        cmd.country,
        cmd.device_type,
        cmd.user_lifecycle_stage,
        sum(cmd.attributed_gmv) as attributed_gmv,
        sum(cmd.transactions) as attributed_transactions
    from {{ ref('campaign_main_dashboard') }} as cmd
    where cast(cmd.attribution_date as date)
        = date_add('day', 1, cast(cmd.sent_date as date))
    group by 1, 2, 3, 4, 5, 6
),

metrics as (
    select
        b.week_start,
        b.type,
        b.category,
        b.country,
        b.device_type,
        b.user_lifecycle_stage,
        b.sents,
        b.opens,
        b.open_rate,
        b.clicks,
        b.ctr,
        b.uninstalls,
        b.unsubscribes,
        a.users,
        c.attributed_gmv,
        c.attributed_transactions
    from users as a
    inner join engagement as b
        on a.week_start = b.week_start
        and a.type = b.type
        and a.category = b.category
        and a.country = b.country
        and a.device_type = b.device_type
        and a.user_lifecycle_stage = b.user_lifecycle_stage
    inner join gmv as c
        on b.week_start = c.week_start
        and b.type = c.type
        and b.category = c.category
        and b.country = c.country
        and b.device_type = c.device_type
        and b.user_lifecycle_stage = c.user_lifecycle_stage
)

select
    m.week_start,
    m.type,
    m.category,
    m.country,
    m.device_type,
    m.user_lifecycle_stage,
    m.sents,
    m.opens,
    m.open_rate,
    m.clicks,
    m.ctr,
    m.uninstalls,
    m.unsubscribes,
    m.users,
    m.attributed_gmv,
    m.attributed_transactions,
    r.mega_region as region
from metrics as m
left join {{ ref('sweeper_dev__dim_region_country') }} as r
    on m.country = r.country_code
