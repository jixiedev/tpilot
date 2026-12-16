{{ config(materialized='view') }}

{#
  Logical Tableau view — Supply Data / KA Dashboard / Custom SQL Query
  (mid_uploadings_and_sale).

  Grain matches catalog view.sql: one row per
  (week_sat, company_name, bd_rep, mid_cnt, wss_tier) after
  (1) KA roster (ka_list2022 with bd_rep not null), (2) daily commerce +
  MQS + KA bucket rollup to Saturday week_sat, (3) INNER JOIN to merchants
  with a single distinct Saturday wss_tier over the MQS-log window,
  (4) LEFT JOIN Super BD weekly uploadings / listings_with_pb and
  active_listings.

  Rolling date windows from view.sql are preserved (they define bb
  membership and the commerce lookback). week_sat is cast to date
  (varchar in Custom SQL) for MetricFlow; joins to week_end_date.

  Source catalog:
  semantic_layer/prompts/src/tableau/supply_data/ka_dashboard/mid_uploadings_and_sale__c4afa742_0d73_9a.json
#}

with a as (

    select
        cast(
            date_add('day', 5, date_trunc('week', b.dt))
            as date
        ) as week_sat,
        a.company_name,
        a.bd_rep,
        c.wss_tier,
        a.merchant_id,
        d.mid as mid_cnt,
        sum(b.gmv) as gmv,
        sum(b.num_orders_m) as num_orders_m,
        sum(b.impressions) as impressions,
        sum(b.spend) as pb_spend
    from {{ ref('ka_list2022') }} as a
    left join {{ ref('daily_commerce_merchant_metrics') }} as b
        on a.merchant_id = b.merchant_id
    left join {{ ref('merchant_mqs_logging') }} as c
        on a.merchant_id = c.merchant_id
        and b.dt = c.datestr
    left join {{ ref('ka_bucket') }} as d
        on a.company_name = d.company_name
    where a.bd_rep is not null
        and b.dt <= date_add('day', -1, date_trunc('week', current_date))
        and b.dt >= date_add('day', -28, date_trunc('week', current_date))
    group by 1, 2, 3, 4, 5, 6

),

aa as (

    select
        b.datestr as dt,
        a.bd_rep,
        a.company_name,
        a.merchant_id,
        case
            when b.wss_tier is null then 'Unassessed'
            else b.wss_tier
        end as wss_tier
    from {{ ref('ka_list2022') }} as a
    left join {{ ref('merchant_quality_score_log') }} as b
        on a.merchant_id = b.merchant_id
    where b.datestr <= date_add('day', -2, date_trunc('week', current_date))
        and b.datestr >= date_add('day', -23, date_trunc('week', current_date))
        and day_of_week(b.datestr) = 6
        and a.bd_rep is not null

),

bb as (

    select
        aa.bd_rep,
        aa.company_name,
        aa.merchant_id,
        count(distinct aa.wss_tier) as tier_cnt
    from aa
    group by 1, 2, 3
    having count(distinct aa.wss_tier) = 1

),

aggregated as (

    select
        a.week_sat,
        a.company_name,
        a.bd_rep,
        a.mid_cnt,
        a.wss_tier,
        sum(a.pb_spend) * 1.000
            / nullif(
                count(distinct case when a.pb_spend > 0 then a.merchant_id end),
                0
            ) as per_mid_spend,
        sum(a.gmv) as gmv,
        sum(a.num_orders_m) as num_orders_m,
        sum(a.impressions) as mpressions,
        sum(a.pb_spend) as pb_spend,
        sum(t2.monthly_new_uploaded_listings) as monthly_new_uploaded_listings,
        sum(t2.monthly_new_uploaded_listings_with_sales)
            as monthly_new_uploaded_listings_with_sales,
        sum(t2.listings_with_pb) * 7 as listings_with_pb,
        sum(t3.active_listings) as active_listings
    from a
    inner join bb
        on a.merchant_id = bb.merchant_id
    left join {{ ref('super_bd_weekly_data_report') }} as t2
        on a.merchant_id = t2.merchant_id
        and a.week_sat = t2.week_end_date
    left join {{ ref('active_listings') }} as t3
        on a.merchant_id = t3.merchant_id
        and a.week_sat = t3.week_end_date
    group by 1, 2, 3, 4, 5

)

select
    concat(
        cast(aggregated.week_sat as varchar),
        '|',
        coalesce(aggregated.company_name, ''),
        '|',
        coalesce(aggregated.bd_rep, ''),
        '|',
        coalesce(cast(aggregated.mid_cnt as varchar), ''),
        '|',
        coalesce(aggregated.wss_tier, '')
    ) as mid_uploadings_and_sale_row_id,
    aggregated.week_sat,
    aggregated.company_name,
    aggregated.bd_rep,
    aggregated.mid_cnt,
    aggregated.wss_tier,
    aggregated.per_mid_spend,
    aggregated.gmv,
    aggregated.num_orders_m,
    aggregated.mpressions,
    aggregated.pb_spend,
    aggregated.monthly_new_uploaded_listings,
    aggregated.monthly_new_uploaded_listings_with_sales,
    aggregated.listings_with_pb,
    aggregated.active_listings
from aggregated
