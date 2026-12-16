{{ config(materialized='view') }}

{#
  Logical Tableau view — Logistics / SEC Logistics Report /
  Delivered Fact Trans.

  Catalog view.sql aggregates to (order_quarter, Is_Tracked_Flag) with
  COUNT CASE ontime_orders / mature_orders, AVG(Paid_Shipping),
  approx_percentile promised/actual TTD, delivery_rate, and COUNT DISTINCT
  Orders/packages. This model keeps fact_trans_detail line grain after the
  wishpost dt='2022-10-11' LEFT JOIN so MetricFlow count_distinct / average /
  sum / ratio can reproduce those rollups via group-by. approx_percentile
  p50/p90 measures are query-time only (MetricFlow cannot express them).

  Business filter state NOT IN (0, 4, 10) is preserved.
  Extract windows:
    - a.dt >= '2019-12-20'
    - date_trunc('day', from_unixtime(released_to_merchant_time)) >= '2020-01-01'
  are left as query-time filters.

  Source catalog:
  semantic_layer/prompts/src/tableau/logistics/sec_logistics_report/delivered__cec5b852_2ee9_dc.json
#}

with wishpost_snapshot as (
    select
        w.tracking_id,
        w.tracking_id_post,
        w.delivery_program,
        w.order_channel_post,
        w.order_channel,
        w.delivered_ts,
        w.registered_post,
        w.registered,
        w.gmv,
        w.merchant_id
    from {{ ref('wishpost_order_clean_full_cycle_all') }} as w
    where w.dt = date '2022-10-11'
)

select
    a.transaction_variation_id,
    a.c_transaction_id,
    a.m_transaction_id,
    a.tracking_id,
    a.merchant_id,
    a.paid_shipping,
    a.delivered as delivered_unix,
    a.released_to_merchant_time,
    a.max_shipping_time_shown,
    a.dt as fact_dt,
    b.delivered_ts as wishpost_delivered_ts,

    -- view.sql group-by / agg time key
    cast(
        date_trunc(
            'quarter',
            cast(from_unixtime(a.released_to_merchant_time) as date)
        ) as date
    ) as order_quarter,

    coalesce(b.registered_post, b.registered) as is_tracked_flag,

    cast(from_unixtime(a.released_to_merchant_time) as date) as transaction_date,

    -- coalesce wishpost first (matches ontime / ttd / delivery in view.sql)
    cast(
        from_unixtime(coalesce(b.delivered_ts, a.delivered)) as date
    ) as delivered_ts,

    -- actual TTD days; null → 9999 matches view.sql approx_percentile input
    coalesce(
        (coalesce(b.delivered_ts, a.delivered) - a.released_to_merchant_time)
        / 86400,
        9999
    ) as ttd_days_for_percentile,

    cast(
        (
            coalesce(b.delivered_ts, a.delivered) - a.released_to_merchant_time
        ) / 86400 as double
    ) as ttd_in_days,

    -- view.sql ontime_orders = count(CASE WHEN ... THEN m_transaction_id end)
    case
        when coalesce(b.delivered_ts, a.delivered)
            <= a.released_to_merchant_time + a.max_shipping_time_shown * 86400
            and a.m_transaction_id is not null
            then 1
        else 0
    end as ontime_line_flag,

    -- view.sql mature_orders = count(CASE WHEN promise deadline <= now ...)
    case
        when a.released_to_merchant_time + a.max_shipping_time_shown * 86400
            <= to_unixtime(current_timestamp)
            and a.m_transaction_id is not null
            then 1
        else 0
    end as mature_line_flag,

    -- delivery_rate numerator: SUM(CASE WHEN delivered IS NOT NULL THEN 1 ...)
    case
        when coalesce(b.delivered_ts, a.delivered) is not null then 1
        else 0
    end as delivered_line_flag

from {{ ref('fact_trans_detail') }} as a
left join wishpost_snapshot as b
    on a.tracking_id = b.tracking_id
    and a.merchant_id = b.merchant_id
where a.state not in (0, 4, 10)
