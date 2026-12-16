{{ config(materialized='view') }}

{#
  Tableau logical view: Logistics / 124 performance data / Custom SQL Query.
  Implements catalog view.sql over wishpost_order_clean_full_cycle_all
  INNER JOIN large_cargo_logistics_linehaul_bill_parcel_map_cn_mongo.

  MetricFlow cannot reproduce approx_percentile (p90/p95), so this model
  matches the Custom SQL pre-aggregation at report_date × quotation_number
  rather than a finer tracking grain.

  Snapshot partition selection a.dt = yesterday is preserved (WishPost
  order-book snapshot; required to avoid multi-partition double-count).
  Arrive-carrier 90-day window and lcl.dt 100-day partition window are
  baked in because those columns are not exposed on the extract output
  (cannot be applied as MetricFlow query-time filters on this model).

  Source catalog:
  semantic_layer/prompts/src/tableau/logistics/124_performance_data/124_by_quotation_number__10e53d51_32b0_b0.json
#}

with base as (

    select
        coalesce(a.shipping_country, a.order_recipient_country_short_en) as country,
        lcl.combined_order_number,
        a.tracking_id,
        a.tracking_id_post,
        coalesce(a.pickup_ts, a.arrive_hub_ts, a.arrive_warehouse_ts) as pickup_ts,
        coalesce(a.delivered_ts, 0) as delivered_ts,
        coalesce(a.arrive_carrier_ts, 0) as arrive_carrier_ts,
        case
            when (
                a.delivered_ts is null
                or a.released_to_merchant_time is null
            ) then 9999
            else 1.0000 * (a.delivered_ts - a.released_to_merchant_time) / 86400
        end as ttd,
        case
            when (
                a.delivered_ts is null
                or coalesce(
                    a.pickup_ts,
                    a.arrive_hub_ts,
                    a.arrive_warehouse_ts
                ) is null
            ) then 9999
            else 1.0000 * (
                a.delivered_ts
                - coalesce(
                    a.pickup_ts,
                    a.arrive_hub_ts,
                    a.arrive_warehouse_ts
                )
            ) / 86400
        end as transit_time,
        case
            when (
                a.delivered_ts is null
                or a.arrive_carrier_ts is null
            ) then 9999
            else 1.0000 * (a.delivered_ts - a.arrive_carrier_ts) / 86400
        end as arrive_carrier_ttd,
        case
            when (
                a.delivered_ts is null
                or a.arrive_transithub_ts is null
            ) then 9999
            else 1.0000 * (a.delivered_ts - a.arrive_transithub_ts) / 86400
        end as arrive_transit_hub_ttd,
        case
            when (
                a.delivered_ts is not null
                and coalesce(
                    a.pickup_ts,
                    a.arrive_hub_ts,
                    a.arrive_warehouse_ts
                ) is not null
                and (
                    a.delivered_ts
                    - coalesce(
                        a.pickup_ts,
                        a.arrive_hub_ts,
                        a.arrive_warehouse_ts
                    )
                ) <= 86400 * 14
            ) then a.tracking_id
            else null
        end as d14_on_time,
        case
            when a.delivered_ts is null then null
            when (a.delivered_ts - a.arrive_carrier_ts) <= 6 * 86400 then 6
            when (a.delivered_ts - a.arrive_carrier_ts) <= 7 * 86400 then 7
            when (a.delivered_ts - a.arrive_carrier_ts) <= 8 * 86400 then 8
            else 0
        end as d_flag
    from {{ ref('wishpost_order_clean_full_cycle_all') }} as a
    inner join {{ ref('large_cargo_logistics_linehaul_bill_parcel_map_cn_mongo') }} as lcl
        on a.tracking_id_post = lcl.tracking_number
    where cast(from_unixtime(a.arrive_carrier_ts) as date) >= cast(
            from_unixtime(to_unixtime(current_timestamp) + 28800)
            - interval '90' day as date
        )
      and cast(lcl.dt as date) > cast(
            from_unixtime(to_unixtime(current_timestamp) - 100 * 86400) as date
        )
      and a.dt = current_date - interval '1' day

)

select
    current_date as report_date,
    combined_order_number as quotation_number,
    max(country) as country,
    count(distinct tracking_id) as tracking_id_cnt,
    count(distinct tracking_id_post) as tracking_id_post_cnt,
    case
        when round(approx_percentile(ttd, 1, 0.90, 0.001), 1) = 9999
            then null
        else round(approx_percentile(ttd, 1, 0.90, 0.001), 1)
    end as ttd_p90,
    case
        when round(approx_percentile(ttd, 1, 0.95, 0.001), 1) = 9999
            then null
        else round(approx_percentile(ttd, 1, 0.95, 0.001), 1)
    end as ttd_p95,
    case
        when round(approx_percentile(transit_time, 1, 0.90, 0.001), 1) = 9999
            then null
        else round(approx_percentile(transit_time, 1, 0.90, 0.001), 1)
    end as transit_time_p90,
    case
        when round(approx_percentile(transit_time, 1, 0.95, 0.001), 1) = 9999
            then null
        else round(approx_percentile(transit_time, 1, 0.95, 0.001), 1)
    end as transit_time_p95,
    case
        when round(approx_percentile(arrive_carrier_ttd, 1, 0.90, 0.001), 1) = 9999
            then null
        else round(approx_percentile(arrive_carrier_ttd, 1, 0.90, 0.001), 1)
    end as arrive_carrier_ttd_p90,
    case
        when round(approx_percentile(arrive_carrier_ttd, 1, 0.95, 0.001), 1) = 9999
            then null
        else round(approx_percentile(arrive_carrier_ttd, 1, 0.95, 0.001), 1)
    end as arrive_carrier_ttd_p95,
    case
        when round(approx_percentile(arrive_transit_hub_ttd, 1, 0.90, 0.001), 1) = 9999
            then null
        else round(approx_percentile(arrive_transit_hub_ttd, 1, 0.90, 0.001), 1)
    end as arrive_transit_hub_ttd_p90,
    case
        when round(approx_percentile(arrive_transit_hub_ttd, 1, 0.95, 0.001), 1) = 9999
            then null
        else round(approx_percentile(arrive_transit_hub_ttd, 1, 0.95, 0.001), 1)
    end as arrive_transit_hub_ttd_p95,
    1.000 * count(distinct d14_on_time)
        / count(distinct tracking_id) as d14_on_time_rate,
    1.000 * count(
        distinct case
            when delivered_ts <> 0 then tracking_id
            else null
        end
    ) / count(distinct tracking_id) as delivery_rate,
    1.000 * count(
        distinct case
            when d_flag = 6 then tracking_id
            else null
        end
    ) / count(distinct tracking_id) as less6d_delivery_rate,
    1.000 * count(
        distinct case
            when d_flag in (6, 7) then tracking_id
            else null
        end
    ) / count(distinct tracking_id) as less7d_delivery_rate,
    1.000 * count(
        distinct case
            when d_flag in (6, 7, 8) then tracking_id
            else null
        end
    ) / count(distinct tracking_id) as less8d_delivery_rate,
    1.000 * count(
        distinct case
            when d_flag = 0 then tracking_id
            else null
        end
    ) / count(distinct tracking_id) as over8d_delivery_rate
from base
group by 1, 2
