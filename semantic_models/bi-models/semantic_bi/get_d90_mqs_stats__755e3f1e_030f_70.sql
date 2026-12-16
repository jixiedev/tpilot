{{ config(materialized='view') }}

{#
  Logical Tableau view — Supply Data / MQS Dashboard / Custom SQL Query
  (get_d90_mqs_stats).

  Implements catalog view.sql over Hive refs:
    supply.alli_mid_tier_daily_stats_country_category
      LEFT JOIN supply.merchant_mqs_logging on dt = datestr + merchant_id
      LEFT JOIN wish.dim_all_merchants on merchant_id
      → (dt, score_tier, country, bd_rep) D90-window and week slice measures
    supply.merchant_mqs_logging (latest datestr)
      LEFT JOIN wish.dim_all_merchants
      → active_mids_sale_d90 at (dt, score_tier, country, bd_rep)
    then gmv_and_orders FULL OUTER JOIN merchant_count on
      (dt, score_tier, country, bd_rep), filtered to a.dt / a.score_tier
      not null.

  Grain: one row per (dt, score_tier, country, bd_rep) with pre-aggregated
  GMV / orders / impressions / ATC week and lookback measures; MID count
  populated on the latest merchant_mqs_logging datestr only.

  Extract lookback from view.sql left as query-time filter:
    - date(a.dt) >= date_add('day', -91, current_date)

  Source catalog:
  semantic_layer/prompts/src/tableau/supply_data/mqs_dashboard/get_d90_mqs_stats__755e3f1e_030f_70.json
#}

with gmv_and_orders as (

    select
        b.datestr as dt,
        b.score_tier,
        a.country,
        c.bd_rep,
        sum(a.gmv) as gmvd90,
        sum(a.num_orders) as num_ordersd90,
        sum(a.impressions) as impressions_d90,
        sum(a.atc_all) as atc_d90,
        date_trunc('week', date_add('day', -7, current_date)) as curr_week_start,
        date_add(
            'day',
            6,
            date_trunc('week', date_add('day', -7, current_date))
        ) as curr_week_end,
        sum(
            case
                when a.dt >= date_trunc('week', date_add('day', -7, current_date))
                    and a.dt < date_add(
                        'day',
                        7,
                        date_trunc('week', date_add('day', -7, current_date))
                    )
                then a.gmv
            end
        ) as cur_week_gmv,
        sum(
            case
                when a.dt >= date_trunc('week', date_add('day', -7, current_date))
                    and a.dt < date_add(
                        'day',
                        7,
                        date_trunc('week', date_add('day', -7, current_date))
                    )
                then a.num_orders
            end
        ) as cur_week_num_orders,
        sum(
            case
                when a.dt >= date_trunc('week', date_add('day', -7, current_date))
                    and a.dt < date_add(
                        'day',
                        7,
                        date_trunc('week', date_add('day', -7, current_date))
                    )
                then a.impressions
            end
        ) as cur_week_impressions,
        sum(
            case
                when a.dt >= date_trunc('week', date_add('day', -7, current_date))
                    and a.dt < date_add(
                        'day',
                        7,
                        date_trunc('week', date_add('day', -7, current_date))
                    )
                then a.atc_all
            end
        ) as cur_week_num_atc,
        count(
            distinct case
                when a.dt >= date_trunc('week', date_add('day', -7, current_date))
                    and a.dt < date_add(
                        'day',
                        7,
                        date_trunc('week', date_add('day', -7, current_date))
                    )
                then a.dt
            end
        ) as cur_week_num_days,
        sum(
            case
                when a.dt >= date_trunc('week', date_add('day', -14, current_date))
                    and a.dt < date_trunc('week', date_add('day', -7, current_date))
                then a.gmv
            end
        ) as prev_week_gmv,
        sum(
            case
                when a.dt >= date_trunc('week', date_add('day', -14, current_date))
                    and a.dt < date_trunc('week', date_add('day', -7, current_date))
                then a.num_orders
            end
        ) as prev_week_num_orders,
        sum(
            case
                when a.dt >= date_trunc('week', date_add('day', -14, current_date))
                    and a.dt < date_trunc('week', date_add('day', -7, current_date))
                then a.impressions
            end
        ) as prev_week_impressions,
        sum(
            case
                when a.dt >= date_trunc('week', date_add('day', -14, current_date))
                    and a.dt < date_trunc('week', date_add('day', -7, current_date))
                then a.atc_all
            end
        ) as prev_week_atc,
        count(
            distinct case
                when a.dt >= date_trunc('week', date_add('day', -14, current_date))
                    and a.dt < date_trunc('week', date_add('day', -7, current_date))
                then a.dt
            end
        ) as prev_week_num_days
    from {{ ref('alli_mid_tier_daily_stats_country_category') }} as a
    left join {{ ref('merchant_mqs_logging') }} as b
        on a.dt = b.datestr
        and a.merchant_id = b.merchant_id
    left join {{ ref('wish__dim_all_merchants') }} as c
        on c.merchant_id = b.merchant_id
    group by 1, 2, 3, 4

),

aa as (

    select max(datestr) as t
    from {{ ref('merchant_mqs_logging') }}

),

merchant_count as (

    select
        aa.t as dt,
        a.score_tier,
        f.bd_rep,
        coalesce(f.suspected_country, f.merchant_country) as country,
        count(distinct a.merchant_id) as active_mids_sale_d90
    from {{ ref('merchant_mqs_logging') }} as a
    left join {{ ref('wish__dim_all_merchants') }} as f
        on a.merchant_id = f.merchant_id
    inner join aa
        on a.datestr = aa.t
    where a.active_past_sale_d90 = 'true'
    group by 1, 2, 3, 4

)

select
    concat(
        coalesce(cast(coalesce(a.dt, b.dt) as varchar), ''),
        '|',
        coalesce(coalesce(a.score_tier, b.score_tier), ''),
        '|',
        coalesce(coalesce(a.country, b.country), ''),
        '|',
        coalesce(a.bd_rep, '')
    ) as get_d90_mqs_stats_row_id,
    coalesce(a.dt, b.dt) as dt,
    a.curr_week_start,
    a.curr_week_end,
    coalesce(a.score_tier, b.score_tier) as score_tier,
    case
        when coalesce(a.score_tier, b.score_tier) = 'Early Stage' then 'Unassessed'
        else coalesce(a.score_tier, b.score_tier)
    end as score_tier_label,
    coalesce(a.country, b.country) as country,
    a.bd_rep,
    current_timestamp as refresh_time,
    concat(
        'Last Refresh Time:                         ',
        cast(current_timestamp as varchar)
    ) as last_refresh_time_label,
    concat(
        'Start date of last week:              ',
        cast(a.curr_week_start as varchar)
    ) as last_week_beginning_label,
    concat(
        'End date of last week:                 ',
        cast(a.curr_week_end as varchar)
    ) as last_week_end_label,
    coalesce(a.gmvd90, 0) as gmvd90,
    coalesce(a.num_ordersd90, 0) as num_ordersd90,
    coalesce(a.impressions_d90, 0) as impressions_d90,
    coalesce(a.atc_d90, 0) as atc_d90,
    coalesce(b.active_mids_sale_d90, 0) as active_mids_sale_d90,
    coalesce(a.cur_week_gmv, 0) as cur_week_gmv,
    coalesce(a.cur_week_num_orders, 0) as cur_week_num_orders,
    coalesce(a.cur_week_impressions, 0) as cur_week_impressions,
    coalesce(a.cur_week_num_atc, 0) as cur_week_num_atc,
    coalesce(a.cur_week_num_days, 0) as cur_week_num_days,
    coalesce(a.prev_week_gmv, 0) as prev_week_gmv,
    coalesce(a.prev_week_num_orders, 0) as prev_week_num_orders,
    coalesce(a.prev_week_impressions, 0) as prev_week_impressions,
    coalesce(a.prev_week_atc, 0) as prev_week_atc,
    coalesce(a.prev_week_num_days, 0) as prev_week_num_days
from gmv_and_orders as a
full outer join merchant_count as b
    on a.dt = b.dt
    and a.score_tier = b.score_tier
    and a.country = b.country
    and a.bd_rep = b.bd_rep
where a.dt is not null
    and a.score_tier is not null
