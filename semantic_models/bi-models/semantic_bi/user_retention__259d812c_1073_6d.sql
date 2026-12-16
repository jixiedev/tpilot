{{ config(materialized='view') }}

{#
  Logical Tableau view — Supply Data / MQS Dashboard / Custom SQL Query
  (user_retention).

  Implements catalog view.sql over Hive refs:
    sweeper_dev.user_purchase_retention
      LEFT JOIN user_score (avg MQS score from wish.fact_trans_detail
        orders × supply.merchant_quality_score_log by merchant week)
    on (user_id, o_purchase_date, country)

  Catalog view.sql rolls to (week_beg_dt, country, tier) with UNION ALL
  country='ALL' and pre-aggregated retention rates. This model keeps the
  finer user_purchase_retention grain (user_id × o_purchase_date ×
  country × client × product_category) with week_beg_dt =
  date_trunc('week', o_purchase_date) and WSS tier from avg(score) so
  MetricFlow can reproduce user / GMV retention via count_distinct +
  sum + ratio metrics and group-by. country='ALL' is query-time (omit
  country from group-by), not a baked UNION ALL row.

  Extract windows from view.sql left as query-time filters:
    - o_purchase_date <= date_add('day', -60, current_date)
    - o_purchase_date >= date '2021-01-01'
  Orders / WSS CTE lower bounds (dt >= 2020-12-01, datestr >= 2020-10-01)
  are kept inside the score / tier path.

  Source catalog:
  semantic_layer/prompts/src/tableau/supply_data/mqs_dashboard/user_retention__259d812c_1073_6d.json
#}

with orders as (
    select distinct
        m.user_id,
        m.merchant_id,
        m.dt as o_purchase_date,
        date_trunc('week', m.dt) as week_beg_dt,
        case
            when m.shipping_country in (
                'US', 'FR', 'GB', 'IT', 'AU', 'CA', 'DE', 'BR', 'JP', 'CH', 'NL', 'ES'
            ) then m.shipping_country
            else 'ROW'
        end as country
    from {{ ref('fact_trans_detail') }} as m
    where m.dt >= date '2020-12-01'
        and coalesce(m.is_ltd_product, 'false') != 'true'
        and m.order_approved_time is not null
        and (m.is_ltd_product is null or m.is_ltd_product = 'false')
        and m.order_state not in (0, 4, 10, 12)
        and m.released_to_merchant_time is not null
),

wss as (
    select
        date_trunc('week', mqs.datestr) as week_beg_dt,
        mqs.merchant_id,
        avg(mqs.score) as score
    from {{ ref('merchant_quality_score_log') }} as mqs
    where mqs.datestr >= date '2020-10-01'
    group by 1, 2
),

user_score as (
    select
        a.user_id,
        a.o_purchase_date,
        a.country,
        avg(wss.score) as score
    from orders as a
    left join wss
        on a.merchant_id = wss.merchant_id
        and a.week_beg_dt = wss.week_beg_dt
    group by 1, 2, 3
)

select
    concat(
        cast(date_trunc('week', a.o_purchase_date) as varchar),
        '|',
        coalesce(a.country, ''),
        '|',
        case
            when b.score = 4.5 then 'UNASSESSED'
            when b.score < 4.5 then 'BAN'
            when b.score < 6.5 then 'BRONZE'
            when b.score < 8 then 'SILVER'
            when b.score < 9 then 'GOLD'
            when b.score >= 9 then 'PLATINUM'
            else 'UNASSESSED'
        end,
        '|',
        cast(a.user_id as varchar),
        '|',
        cast(a.o_purchase_date as varchar),
        '|',
        coalesce(a.client, ''),
        '|',
        coalesce(a.product_category, '')
    ) as user_retention_row_id,
    date_trunc('week', a.o_purchase_date) as week_beg_dt,
    a.o_purchase_date,
    a.country,
    case
        when b.score = 4.5 then 'UNASSESSED'
        when b.score < 4.5 then 'BAN'
        when b.score < 6.5 then 'BRONZE'
        when b.score < 8 then 'SILVER'
        when b.score < 9 then 'GOLD'
        when b.score >= 9 then 'PLATINUM'
        else 'UNASSESSED'
    end as tier,
    a.user_id,
    a.client,
    a.product_category,
    a.m0_gmv,
    a.m1_gmv,
    a.m3_gmv,
    a.m6_gmv,
    case when a.m1_gmv > 0 then 1 else 0 end as has_m1_gmv,
    case when a.m3_gmv > 0 then 1 else 0 end as has_m3_gmv,
    case when a.m6_gmv > 0 then 1 else 0 end as has_m6_gmv,
    current_timestamp as extract_last_updated,
    concat(
        'Dashboard Last Refresh Time: ',
        cast(current_timestamp as varchar)
    ) as last_refresh
from {{ ref('user_purchase_retention') }} as a
left join user_score as b
    on a.user_id = b.user_id
    and a.o_purchase_date = b.o_purchase_date
    and a.country = b.country
