{{ config(materialized='view') }}

{#
  Logical Tableau view — Merchant Risk / Merchant Risk / Custom SQL Query
  (time_to_detect).
  Catalog view.sql is already aggregated to (flag calendar date, merchant_id,
  merch_age) with AVG of the time-to-detection CASE. Nested min(order lag) +
  merch_age / latest_order_time filters cannot be reproduced via a finer grain
  + simple MetricFlow group-by, so this model matches that extract grain.

  Source catalog:
  semantic_layer/prompts/src/tableau/merchant_risk/merchant_risk/time_to_detect__7235a845_7b56_e6.json
#}

with frauds as (
    select
        ff.merchant_id,
        to_unixtime(cast(ff.date_added as date)) as timestamp_added
    from {{ ref('flagged_fraud') }} as ff
    where ff.date_added is not null
      and ff.date_added <> '11/30/2021'
),

fraud_day_counts as (
    select
        timestamp_added,
        count(*) as new_frauds
    from frauds
    group by timestamp_added
),

recent_frauds as (
    select
        frauds.merchant_id,
        frauds.timestamp_added,
        fraud_day_counts.new_frauds,
        (
            frauds.timestamp_added
            - from_base(substr(frauds.merchant_id, 1, 8), 16)
        ) as merch_age
    from frauds
    inner join fraud_day_counts
        on fraud_day_counts.timestamp_added = frauds.timestamp_added
),

merchant_order_stats as (
    select
        f.merchant_id,
        recent_frauds.timestamp_added,
        count(*) as num_lifetime_order,
        recent_frauds.merch_age,
        min(recent_frauds.timestamp_added - f.order_time) as latest_order_time
    from {{ ref('fact_trans_detail') }} as f
    inner join recent_frauds
        on recent_frauds.merchant_id = f.merchant_id
        and recent_frauds.timestamp_added >= f.order_time
    group by
        f.merchant_id,
        recent_frauds.timestamp_added,
        recent_frauds.merch_age
)

select
    concat(
        coalesce(cast(merchant_order_stats.merchant_id as varchar), ''),
        '|',
        coalesce(
            cast(
                date(from_unixtime(merchant_order_stats.timestamp_added)) as varchar
            ),
            ''
        )
    ) as time_to_detect_id,

    cast(
        date(from_unixtime(merchant_order_stats.timestamp_added)) as date
    ) as timestamp_added,

    merchant_order_stats.merchant_id as merchant_id,

    merchant_order_stats.merch_age as merch_age,

    avg(
        case
            when merchant_order_stats.merch_age >= 31 * 86400
                then merchant_order_stats.latest_order_time / 86400.0
            else merchant_order_stats.merch_age / 86400.0
        end
    ) as dates_to_detection

from merchant_order_stats
where merchant_order_stats.merch_age <= 31 * 86400
   or merchant_order_stats.latest_order_time <= 31 * 86400
group by
    1,
    2,
    3,
    4
