{{ config(materialized='view') }}

{#
  Tableau logical view: Product Data / Revenue Summary / Custom SQL Query
  (monthly buyer retention by cohort month × shipping geo × lag month).

  Catalog view.sql:
    1) dedup — DISTINCT user × month × region × country_name from
       analytics.daily_rev_tahoe INNER JOIN core_data.dim_region_country
       on shipping_country = country_code
    2) agg_country — self-join dedup for cohort → later-month retention
    3) cohort_summary — COUNT(DISTINCT user_id) as cohort_buyers
    4) buyer_tracking — LEFT JOIN retention counts onto cohorts
    5) final — cohort_month × country × region × lag_month ×
       ds_month_value with pre-aggregated cohort_buyers / buyers

  Pre-aggregated at extract grain so Tableau SUM(buyers) /
  SUM(cohort_buyers) matches sheet rollups within a Months Since Cohort
  slice. Platform is a workbook CASE over country_name (typo
  'Great Britian' preserved).

  Extract windows from view.sql left as query-time filters:
    date_trunc('month', order_approved_day) >= date '2023-05-01'
    date_trunc('month', order_approved_day) < date_trunc('month', current_date)

  dim_region_country is collapsed to latest snapshot per country_code
  (max_by … dt) so the multi-snapshot Hive wrapper does not fan out;
  view.sql joined the physical table without an explicit collapse
  (typically partition-pruned to one snapshot).

  Business dating uses order_approved_day (America/Los_Angeles) from the
  Hive wrapper — equivalent to view.sql from_unixtime(order_approved_time,
  'America/Los_Angeles').

  Source catalog:
  semantic_layer/prompts/src/tableau/product_data/revenue_summary/monthly_retention__972fc4a5_84d3_69.json
#}

with region_country as (
    select
        geo.country_code,
        max_by(geo.country_name, geo.dt) as country_name,
        max_by(geo.region, geo.dt) as region
    from {{ ref('core_data__dim_region_country') }} as geo
    group by geo.country_code
),

dedup as (
    select distinct
        cast(date_trunc('month', rev.order_approved_day) as date) as ds_month,
        geo.region,
        geo.country_name,
        rev.user_id
    from {{ ref('daily_rev_tahoe') }} as rev
    inner join region_country as geo
        on rev.shipping_country = geo.country_code
),

agg_country as (
    select
        a.ds_month as ret_month,
        a.region,
        a.country_name,
        b.ds_month,
        date_diff('month', a.ds_month, b.ds_month) as ds_month_value,
        a.user_id
    from dedup as a
    inner join dedup as b
        on a.user_id = b.user_id
        and b.ds_month >= a.ds_month
),

cohort_summary as (
    select
        ds_month as cohort_month,
        country_name,
        region,
        count(distinct user_id) as cohort_buyers
    from dedup
    group by ds_month, country_name, region
),

buyer_tracking as (
    select
        a.cohort_month,
        a.country_name,
        a.region,
        b.ds_month,
        b.ds_month_value,
        a.cohort_buyers,
        count(distinct b.user_id) as buyers
    from cohort_summary as a
    left join agg_country as b
        on a.cohort_month = b.ret_month
        and a.region = b.region
        and a.country_name = b.country_name
    group by
        a.cohort_month,
        a.country_name,
        a.region,
        b.ds_month,
        b.ds_month_value,
        a.cohort_buyers
)

select
    concat(
        cast(bt.cohort_month as varchar),
        '|',
        coalesce(bt.country_name, ''),
        '|',
        coalesce(bt.region, ''),
        '|',
        cast(bt.ds_month as varchar),
        '|',
        cast(bt.ds_month_value as varchar)
    ) as monthly_retention_id,
    bt.cohort_month,
    bt.country_name,
    bt.region,
    bt.ds_month as lag_month,
    bt.ds_month_value,
    case
        when bt.country_name in (
            'Switzerland', 'Germany', 'Italy', 'Great Britian'
        ) then 'Wish-O'
        when bt.country_name in (
            'United States of America', 'Canada', 'Japan', 'South Korea'
        ) then 'Wish+'
        when bt.country_name in (
            'France',
            'Czech Republic',
            'Netherlands',
            'Norway',
            'Spain',
            'Belgium',
            'Austria',
            'Denmark',
            'Sweden'
        ) then 'ROW 9'
        else 'Other'
    end as platform,
    bt.cohort_buyers,
    bt.buyers
from buyer_tracking as bt
where bt.ds_month is not null
