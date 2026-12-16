{{ config(materialized='view') }}

{#
  Tableau logical view: Logistics / 124 performance data / Custom SQL Query
  (smart parcel). Implements catalog view.sql over wishpost order + payment
  Hive wrappers.

  Grain is pre-aggregated:
    - shipping_profile: country × customer × maturity flags × order_created_date
      × arrive_epc_date × latest_shipping_status × is_cancelled
    - shipping_performance: country × customer × arrive_epc_week (stored in
      order_created_date / arrive_epc_date) with TTD avg / approx_percentile
      reused into the same measure column names

  MetricFlow cannot reproduce approx_percentile, so shipping_performance
  stays at the Custom SQL pre-aggregation grain.

  Snapshot partition on full_cycle_all (dt = yesterday) is preserved.
  Hive wrapper wishpost_order_clean omits checkpoint_16_ts; m CTE uses
  null for that fallback (parity gap vs physical Hive table).

  Source catalog:
  semantic_layer/prompts/src/tableau/logistics/124_performance_data/smart_parcel__dffb0236_66d2_6b.json
#}

with payment as (

    select
        t1.to_tracking_id as tracking_id_post,
        case
            when t1.fee_type in (450, 451, 459) then 'linehaul'
            else 'clearance'
        end as fee_type,
        sum(
            case
                when t1.currency = 'USD' then t1.allocated_amount * 6.5
                when t1.currency = 'ZAR' then t1.allocated_amount * 0.45
                else t1.allocated_amount
            end
        ) as fee
    from {{ ref('wishpost_payment_allocation_cn_mongo') }} as t1
    inner join (
        select distinct pod_id
        from {{ ref('wishpost_payment_purchase_dump_cn_mongo') }}
        where dt >= date '2023-09-01'
    ) as t2
        on t1.pod_id = t2.pod_id
    where t1.dt >= '2023-09-01'
      and t1.from_business_type = 15
    group by 1, 2

),

full_cycle as (

    select
        order_created_time,
        arrive_warehouse_ts,
        arrive_carrier_ts,
        arrive_dest_airport_ts,
        arrive_transithub_ts,
        delivered_ts,
        order_recipient_country_short_en,
        tracking_id,
        tracking_id_post,
        actual_weight,
        actual_weight_post,
        cancel_source,
        cancel_reason,
        wishpost_user_id,
        sale_logistics_fee,
        purchase_large_cargo_fee_post,
        purchase_logistics_fee_post,
        purchase_logistics_fee,
        purchase_warehouse_fee,
        parent_channel,
        dt
    from {{ ref('wishpost_order_clean_full_cycle_all') }}
    where dt = current_date - interval '1' day
      and parent_channel in (5064, 5065)

),

pre_post_combine as (

    select
        t1.tracking_id,
        max(t1.user_id) as user_id,
        max(t2.tracking_id) as tracking_id_post,
        max(
            cast(
                replace(
                    t1.actual_weight,
                    'None',
                    cast(t1.weight as varchar)
                ) as double
            )
        ) as actual_weight,
        max(
            cast(
                replace(
                    t2.actual_weight,
                    'None',
                    cast(t2.weight as varchar)
                ) as double
            )
        ) as actual_weight_post,
        max(t1.order_created_time) as order_created_time,
        -- wishpost_order_clean wrapper omits checkpoint_16_ts (arrive EPC);
        -- physical Hive table has it. Null fallback until the wrapper exposes it.
        cast(null as bigint) as checkpoint_16_ts,
        max(t2.order_recipient_country_short_en) as country
    from {{ ref('wishpost_order_clean') }} as t1
    inner join {{ ref('wishpost_order_clean') }} as t2
        on t1.wish_transaction_id = t2.wish_transaction_id
    where t1.parent_channel in (5064, 5065)  -- pre combine
      and t2.parent_channel in (5339, 5340)  -- post combine
      and t1.dt > date '2023-11-01'
      and t2.dt > date '2023-11-01'
    group by 1

),

base as (

    select
        format_datetime(
            from_unixtime(
                coalesce(a.order_created_time, m.order_created_time),
                'Asia/Shanghai'
            ),
            'yyyy-MM-dd'
        ) as order_created_date,
        format_datetime(
            from_unixtime(
                coalesce(a.arrive_warehouse_ts, m.checkpoint_16_ts),
                'Asia/Shanghai'
            ),
            'yyyy-MM-dd'
        ) as arrive_epc_date,
        date_trunc(
            'week',
            cast(
                from_unixtime(
                    coalesce(a.arrive_warehouse_ts, m.checkpoint_16_ts)
                ) as date
            )
        ) as arrive_epc_week,
        format_datetime(
            from_unixtime(a.arrive_carrier_ts, 'Asia/Shanghai'),
            'yyyy-MM'
        ) as arrive_carrier_month,
        case
            when a.order_recipient_country_short_en = 'CN' then m.country
            else coalesce(a.order_recipient_country_short_en, m.country)
        end as country,
        coalesce(a.tracking_id, m.tracking_id) as tracking_id,
        coalesce(a.tracking_id_post, m.tracking_id_post) as tracking_id_post,
        coalesce(a.actual_weight, m.actual_weight) as actual_weight,
        coalesce(a.actual_weight_post, m.actual_weight_post) as actual_weight_post,
        a.cancel_source,
        a.cancel_reason,
        coalesce(a.wishpost_user_id, m.user_id) as customer_id,
        case
            when coalesce(a.wishpost_user_id, m.user_id) = '6163e92ba1d1cb55f5561936'
                then 'Wise'
            else 'YDH'
        end as customer,
        case
            when a.sale_logistics_fee > 0 then a.sale_logistics_fee
            else null
        end as sale_logistics_fee,
        case
            when a.sale_logistics_fee > 0 then 1
            else 0
        end as is_sales_mature,
        case
            when a.purchase_large_cargo_fee_post > 0
                and a.purchase_logistics_fee_post > 0
                then 1
            else 0
        end as is_cost_mature,
        case
            when a.purchase_logistics_fee > 0 then a.purchase_logistics_fee
            else null
        end as purchase_logistics_fee,
        case
            when a.purchase_warehouse_fee > 0 then a.purchase_warehouse_fee
            else null
        end as purchase_warehouse_fee,
        case
            when a.purchase_large_cargo_fee_post > 0
                then a.purchase_large_cargo_fee_post
            else null
        end as purchase_large_cargo_fee_post,
        case
            when a.purchase_logistics_fee_post > 0
                then a.purchase_logistics_fee_post
            else null
        end as purchase_logistics_fee_post,
        case
            when a.delivered_ts is not null then '6_Delivered'
            when a.arrive_transithub_ts is not null then '5_Arrive LM Transithub'
            when a.arrive_dest_airport_ts is not null then '4_Arrive Dest. Airport'
            when a.arrive_carrier_ts is not null then '3_Arrive LM Carrier'
            when coalesce(a.arrive_warehouse_ts, m.checkpoint_16_ts) is not null
                then '2_Arrive EPC Warehouse'
            else '1_Order Created'
        end as latest_shipping_status,
        case
            when a.delivered_ts is null or a.arrive_warehouse_ts is null then 9999
            else 1.0000 * (a.delivered_ts - a.arrive_warehouse_ts) / 86400
        end as ttd_delivered,
        case
            when a.delivered_ts is null or a.arrive_carrier_ts is null then 9999
            else 1.0000 * (a.delivered_ts - a.arrive_carrier_ts) / 86400
        end as ttd_carrier,
        case
            when a.arrive_dest_airport_ts is null or a.arrive_carrier_ts is null
                then 9999
            else 1.0000 * (a.arrive_dest_airport_ts - a.arrive_carrier_ts) / 86400
        end as ttd_linehaul,
        case
            when a.arrive_dest_airport_ts is null or a.delivered_ts is null
                then 9999
            else 1.0000 * (a.delivered_ts - a.arrive_dest_airport_ts) / 86400
        end as ttd_dest_transit
    from full_cycle as a
    full outer join pre_post_combine as m
        on a.tracking_id = m.tracking_id
    where format_datetime(
            from_unixtime(
                coalesce(a.order_created_time, m.order_created_time),
                'Asia/Shanghai'
            ),
            'yyyy-MM'
        ) > '2023-10'

),

shipping_profile as (

    select
        'shipping_profile' as type,
        t1.country,
        t1.customer,
        t1.is_sales_mature,
        t1.is_cost_mature,
        cast(t1.order_created_date as varchar) as order_created_date,
        cast(t1.arrive_epc_date as varchar) as arrive_epc_date,
        case
            when t1.cancel_reason is not null then 'cancelled'
            else t1.latest_shipping_status
        end as latest_shipping_status,
        case
            when t1.cancel_reason is not null then 1
            else 0
        end as is_cancelled,
        count(distinct t1.tracking_id) as order_cnt,
        count(distinct t1.tracking_id_post) as post_order_cnt,
        sum(t1.actual_weight) as order_weight,
        sum(t1.actual_weight_post) as post_order_weight,
        sum(t1.sale_logistics_fee) as sales,
        sum(t1.purchase_warehouse_fee) as warehouse_fee,
        sum(
            case
                when t1.arrive_carrier_month = '2023-11' then t2.fee * 0.6
                else t2.fee
            end
        ) as linehaul_fee,
        sum(
            case
                when t1.arrive_carrier_month = '2023-11' then t3.fee * 0.6
                else t3.fee
            end
        ) as clearance_fee,
        sum(t1.purchase_logistics_fee_post) as lm_logistics_fee
    from base as t1
    left join (
        select *
        from payment
        where fee_type = 'linehaul'
    ) as t2
        on t1.tracking_id_post = t2.tracking_id_post
    left join (
        select *
        from payment
        where fee_type = 'clearance'
    ) as t3
        on t1.tracking_id_post = t3.tracking_id_post
    where t1.country is not null
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9

),

shipping_performance as (

    select
        'shipping_performance' as type,
        country,
        customer,
        1 as is_sales_mature,
        1 as is_cost_mature,
        cast(arrive_epc_week as varchar) as order_created_date,
        cast(arrive_epc_week as varchar) as arrive_epc_date,
        '' as latest_shipping_status,
        -- delivery rate * 1000 (Tableau Delivery Rate = is_cancelled * 0.001)
        1000.0 * count(
            distinct case
                when latest_shipping_status = '6_Delivered' then tracking_id
                else null
            end
        ) / count(distinct tracking_id) as is_cancelled,
        count(distinct tracking_id) as order_cnt,
        case
            when approx_percentile(ttd_delivered, 1, 0.90, 0.001) = 9999 then null
            else round(approx_percentile(ttd_delivered, 1, 0.90, 0.001), 1)
        end as post_order_cnt,
        round(
            avg(case when ttd_delivered = 9999 then null else ttd_delivered end),
            1
        ) as order_weight,
        case
            when approx_percentile(ttd_carrier, 1, 0.90, 0.001) = 9999 then null
            else round(approx_percentile(ttd_carrier, 1, 0.90, 0.001), 1)
        end as post_order_weight,
        round(
            avg(case when ttd_carrier = 9999 then null else ttd_carrier end),
            1
        ) as sales,
        case
            when approx_percentile(ttd_linehaul, 1, 0.90, 0.001) = 9999 then null
            else round(approx_percentile(ttd_linehaul, 1, 0.90, 0.001), 1)
        end as warehouse_fee,
        round(
            avg(case when ttd_linehaul = 9999 then null else ttd_linehaul end),
            1
        ) as linehaul_fee,
        case
            when approx_percentile(ttd_dest_transit, 1, 0.90, 0.001) = 9999
                then null
            else round(approx_percentile(ttd_dest_transit, 1, 0.90, 0.001), 1)
        end as clearance_fee,
        round(
            avg(
                case
                    when ttd_dest_transit = 9999 then null
                    else ttd_dest_transit
                end
            ),
            1
        ) as lm_logistics_fee
    from base
    where arrive_epc_week is not null
      and cancel_reason is null
      and country is not null
    group by 1, 2, 3, 4, 5, 6, 7, 8

),

unioned as (

    select * from shipping_profile
    union all
    select * from shipping_performance

)

select
    type,
    country,
    customer,
    is_sales_mature,
    is_cost_mature,
    order_created_date,
    arrive_epc_date,
    try_cast(order_created_date as date) as order_created_dt,
    try_cast(arrive_epc_date as date) as arrive_epc_dt,
    latest_shipping_status,
    is_cancelled,
    case when is_cancelled = 1 then 'Y' else 'N' end as cancel,
    order_cnt,
    post_order_cnt,
    order_weight,
    post_order_weight,
    sales,
    warehouse_fee,
    linehaul_fee,
    clearance_fee,
    lm_logistics_fee,
    -- Tableau calculated helpers (type-aware / maturity-aware)
    case
        when type = 'shipping_performance' then order_weight
        else null
    end as avg_arrive_epc_delivery,
    case
        when type = 'shipping_performance' then sales
        else null
    end as avg_arrive_carrier_delivery,
    case
        when type = 'shipping_performance' then lm_logistics_fee
        else null
    end as avg_destination_transit,
    case
        when type = 'shipping_performance' then linehaul_fee
        else null
    end as avg_linehaul_transit,
    case
        when type = 'shipping_performance' then is_cancelled * 0.001
        else null
    end as delivery_rate,
    case
        when type = 'shipping_performance' then post_order_cnt
        else null
    end as p90_arrive_epc_delivery,
    case
        when type = 'shipping_performance' then post_order_weight
        else null
    end as p90_arrive_carrier_delivery,
    case
        when type = 'shipping_performance' then clearance_fee
        else null
    end as p90_destination_transit,
    case
        when type = 'shipping_performance' then warehouse_fee
        else null
    end as p90_linehaul_transit,
    case
        when is_cost_mature = 0 then null
        else coalesce(warehouse_fee, 0)
            + coalesce(lm_logistics_fee, 0)
            + coalesce(linehaul_fee, 0)
            + coalesce(clearance_fee, 0)
    end as mature_cost,
    case
        when is_cost_mature = 0 then null
        else order_cnt
    end as mature_order_cnt,
    case
        when is_cost_mature = 0 then null
        else sales
            - (
                coalesce(warehouse_fee, 0)
                + coalesce(lm_logistics_fee, 0)
                + coalesce(linehaul_fee, 0)
                + coalesce(clearance_fee, 0)
            )
    end as mature_profit,
    case
        when is_cost_mature = 0 then null
        else sales
    end as mature_sales,
    case
        when is_sales_mature = 1 then order_cnt
        else null
    end as sales_mature_order_cnt,
    coalesce(warehouse_fee, 0)
        + coalesce(lm_logistics_fee, 0)
        + coalesce(linehaul_fee, 0)
        + coalesce(clearance_fee, 0) as total_cost_row
from unioned
