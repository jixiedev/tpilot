{{ config(materialized='view') }}

{#
  Tableau logical view: Logistics / 124 US Shipping Performance / Custom SQL Query.
  Implements catalog view.sql over five Hive refs.

  MetricFlow cannot reproduce approx_percentile or GROUP BY ROLLUP, so this
  model matches the Custom SQL pre-aggregation (parcel_level → weekly/monthly
  union with rollup(carrier_name, order_channel)).

  Snapshot partition a.dt = max(dt) is preserved (WishPost order-book
  snapshot; required to avoid multi-partition double-count).

  Extract windows left as query-time filters (see YAML config.meta):
    - released_to_merchant_time >= now+8h - 180 days
    - arrive_carrier_ts >= now+8h - 150 days
    - fact_trans_detail.dt > now - 200 days

  Source catalog:
  semantic_layer/prompts/src/tableau/logistics/124_us_shipping_performance/124_benchmark_new_version__d257f002_c356_37.json
#}

with base as (

    select
        a.tracking_id,
        a.tracking_id_post,
        a.shipping_country,
        a.sensitivity_types,
        a.delivery_program,
        a.registered_post,
        a.released_to_merchant_time,
        a.arrive_carrier_ts,
        a.lm_gateway,
        a.order_channel_post,
        a.actual_weight,
        a.actual_weight_post,
        a.receiver_zipcode,
        a.pickup_ts,
        a.arrive_hub_ts,
        a.arrive_warehouse_ts,
        a.arrive_dest_airport_ts,
        a.arrive_transithub_ts,
        a.dt,
        c.max_shipping_time_shown,
        case
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('alabama', 'al')
                then 'Alabama'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('alaska', 'ak')
                then 'Alaska'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('arizona', 'az')
                then 'Arizona'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('arkansas', 'ar')
                then 'Arkansas'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('california', 'ca')
                then 'California'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('colorado', 'co')
                then 'Colorado'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('connecticut', 'ct')
                then 'Connecticut'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('district of columbia', 'dc')
                then 'District of Columbia'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('delaware', 'de')
                then 'Delaware'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('florida', 'fl')
                then 'Florida'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('georgia', 'ga')
                then 'Georgia'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('hawaii', 'hi')
                then 'Hawaii'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('idaho', 'id')
                then 'Idaho'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('illinois', 'il')
                then 'Illinois'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('indiana', 'in')
                then 'Indiana'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('iowa', 'ia')
                then 'Iowa'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('kansas', 'ks')
                then 'Kansas'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('kentucky', 'ky')
                then 'Kentucky'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('louisiana', 'la')
                then 'Louisiana'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('maine', 'me')
                then 'Maine'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('maryland', 'md')
                then 'Maryland'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('massachusetts', 'ma')
                then 'Massachusetts'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('michigan', 'mi')
                then 'Michigan'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('minnesota', 'mn')
                then 'Minnesota'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('mississippi', 'ms')
                then 'Mississippi'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('missouri', 'mo')
                then 'Missouri'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('montana', 'mt')
                then 'Montana'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('nebraska', 'ne')
                then 'Nebraska'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('nevada', 'nv')
                then 'Nevada'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('new hampshire', 'nh')
                then 'New Hampshire'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('new jersey', 'nj')
                then 'New Jersey'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('new mexico', 'nm')
                then 'New Mexico'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('new york', 'ny')
                then 'New York'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('north carolina', 'nc')
                then 'North Carolina'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('north dakota', 'nd')
                then 'North Dakota'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('ohio', 'oh')
                then 'Ohio'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('oklahoma', 'ok')
                then 'Oklahoma'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('oregon', 'or')
                then 'Oregon'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('pennsylvania', 'pa')
                then 'Pennsylvania'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('rhode island', 'ri')
                then 'Rhode Island'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('south carolina', 'sc')
                then 'South Carolina'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('south dakota', 'sd')
                then 'South Dakota'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('tennessee', 'tn')
                then 'Tennessee'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('texas', 'tx')
                then 'Texas'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('utah', 'ut')
                then 'Utah'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('vermont', 'vt')
                then 'Vermont'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('virginia', 'va')
                then 'Virginia'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('washington', 'wa')
                then 'Washington'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('west virginia', 'wv')
                then 'West Virginia'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('wisconsin', 'wi')
                then 'Wisconsin'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('wyoming', 'wy')
                then 'Wyoming'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('american samoa', 'as')
                then 'American Samoa'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('guam', 'gu')
                then 'Guam'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('marshall islands', 'mh')
                then 'Marshall Islands'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in (
                    'northern mariana islands', 'mp'
                )
                then 'Northern Mariana Islands'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('puerto rico', 'pr')
                then 'Puerto Rico'
            when a.shipping_country = 'US'
                and lower(c.shipping_state) in ('virgin islands', 'vi')
                then 'Virgin Islands'
            else 'Other'
        end as shipping_state,
        case
            when a.tracking_id in (
                select distinct tracking_id
                from {{ ref('wishpost_epc_standard_inbound_order_cn_mongo') }}
                where is_premium = true
                  and dt >= date '2022-08-01'
                  and position('1' in special_programs) = 0
            )
            then 1
            else 0
        end as is_15d_order,
        case
            when a.shipping_country = 'ZA' then coalesce(
                a.attempt_delivery_ts,
                a.wait_customer_pickup_ts,
                a.delivered_ts,
                a.delivery_failed_ts
            )
            else a.delivered_ts
        end as delivered_ts_use
    from {{ ref('wishpost_order_clean_full_cycle_all') }} as a
    inner join {{ ref('fact_trans_detail') }} as c
        on a.tracking_id = c.tracking_id
    where a.shipping_country in ('US')
      and a.sensitivity_types not like '%2%'
      and a.delivery_program in ('A+')
      and a.registered_post = 'true'
      and a.dt = (
          select max(dt)
          from {{ ref('wishpost_order_clean_full_cycle_all') }}
      )

),

channels as (

    select
        order_channel as channel,
        max(official_name) as order_channel_name,
        max(carrier_name) as carrier_name,
        max(service_level) as service_level,
        max(service_level_name) as service_level_name,
        max(is_registered) as is_tracked,
        max(
            case
                when sensitivity_types = '[0,1,2]' then 2
                when sensitivity_types = '[0,1]' then 1
                else 0
            end
        ) as sensitivity_type
    from {{ ref('dim_order_channel_cn_mongo') }}
    group by 1

),

parcel_level as (

    select
        a.tracking_id_post,
        max(
            date_trunc(
                'month',
                cast(from_unixtime(a.arrive_carrier_ts) as date)
            )
        ) as arrive_carrier_month,
        max(
            date_trunc(
                'week',
                cast(from_unixtime(a.arrive_carrier_ts) as date)
            )
        ) as arrive_carrier_week,
        max(
            case
                when a.lm_gateway is null or a.lm_gateway = 'None'
                    then g.gateway
                else a.lm_gateway
            end
        ) as gateway,
        max(a.arrive_carrier_ts) as ts_arrive_carrier,
        max(a.shipping_country) as country,
        max(a.shipping_state) as shipping_state,
        max(cast(a.order_channel_post as varchar)) as order_channel,
        max(a.order_channel_post) as order_channel_post,
        max(b.order_channel_name) as order_channel_name,
        max(
            case
                when b.order_channel_name like '%124%' then 'Y'
                else 'N'
            end
        ) as is_124_channel,
        max(b.carrier_name) as carrier_name,
        max(b.service_level) as service_level,
        max(b.service_level_name) as service_level_name,
        max(a.is_15d_order) as is_15d_order,
        max(b.sensitivity_type) as channel_sensitivity_type,
        case
            when max(a.sensitivity_types) like '%2%' then 2
            when max(a.sensitivity_types) like '%1%' then 1
            else 0
        end as sensitivity_types,
        max(a.actual_weight) as actual_weight,
        max(a.actual_weight_post) as actual_weight_post,
        max(
            case
                when (
                    a.delivered_ts_use is null
                    or a.released_to_merchant_time is null
                ) then 9999
                else 1.0000 * (
                    a.delivered_ts_use - a.released_to_merchant_time
                ) / 86400
            end
        ) as ttd_customer,
        max(
            case
                when (
                    a.delivered_ts_use is null
                    or coalesce(
                        a.pickup_ts,
                        a.arrive_hub_ts,
                        a.arrive_warehouse_ts
                    ) is null
                ) then 9999
                else 1.0000 * (
                    a.delivered_ts_use - coalesce(
                        a.pickup_ts,
                        a.arrive_hub_ts,
                        a.arrive_warehouse_ts
                    )
                ) / 86400
            end
        ) as ttd_pickup_delivered,
        max(
            case
                when (
                    a.delivered_ts_use is null
                    or a.arrive_carrier_ts is null
                ) then 9999
                else 1.0000 * (
                    a.delivered_ts_use - a.arrive_carrier_ts
                ) / 86400
            end
        ) as ttd_carrier,
        max(
            case
                when (
                    a.arrive_dest_airport_ts is null
                    or a.arrive_carrier_ts is null
                ) then 9999
                else 1.0000 * (
                    a.arrive_dest_airport_ts - a.arrive_carrier_ts
                ) / 86400
            end
        ) as ttd_linehaul,
        max(
            case
                when (
                    a.delivered_ts_use is null
                    or a.arrive_dest_airport_ts is null
                ) then 9999
                else 1.0000 * (
                    a.delivered_ts_use - a.arrive_dest_airport_ts
                ) / 86400
            end
        ) as ttd_dest_transit,
        max(
            case
                when (
                    a.arrive_transithub_ts is null
                    or a.arrive_dest_airport_ts is null
                ) then 9999
                else 1.0000 * (
                    a.arrive_transithub_ts - a.arrive_dest_airport_ts
                ) / 86400
            end
        ) as ttd_clearance,
        max(
            case
                when (
                    a.delivered_ts_use is null
                    or a.arrive_transithub_ts is null
                ) then 9999
                else 1.0000 * (
                    a.delivered_ts_use - a.arrive_transithub_ts
                ) / 86400
            end
        ) as ttd_lm_vendor,
        max(
            case
                when (
                    a.delivered_ts_use - a.released_to_merchant_time
                ) <= a.max_shipping_time_shown * 86400
                then 1
                else 0
            end
        ) as is_on_time,
        max(
            case
                when a.delivered_ts_use is null then 0
                else 1
            end
        ) as is_delivered
    from base as a
    left join channels as b
        on a.order_channel_post = b.channel
    left join {{ ref('mkl79304_gateway_mapping') }} as g
        on concat('#', substr(a.receiver_zipcode, 1, 3)) = g.zip
    group by 1

),

result as (

    select
        cast(
            format_datetime(
                from_unixtime(to_unixtime(current_timestamp) + 28800),
                'yyyy-MM-dd'
            ) as date
        ) as date_of_update,
        'parcel_level' as report_dimension,
        'weekly' as time_frame,
        cast(arrive_carrier_week as date) as arrive_carrier_date,
        country,
        gateway,
        shipping_state,
        is_124_channel,
        carrier_name,
        order_channel,
        max(channel_sensitivity_type) as channel_sensitivity_type,
        max(order_channel_name) as order_channel_name,
        max(service_level) as service_level,
        max(service_level_name) as service_level_name,
        count(distinct tracking_id_post) as order_cnt,
        sum(actual_weight_post) as total_weight,
        1.000 * sum(is_delivered) / count(*) as delivery_rate,
        1.000 * sum(is_on_time) / count(*) as ontime_rate,
        round(approx_percentile(ttd_customer, 1, 0.95, 0.001), 1)
            as ttd_customer_95p,
        round(approx_percentile(ttd_pickup_delivered, 1, 0.95, 0.001), 1)
            as ttd_pickup_delivered_95p,
        round(approx_percentile(ttd_carrier, 1, 0.95, 0.001), 1)
            as ttd_carrier_95p,
        round(approx_percentile(ttd_linehaul, 1, 0.95, 0.001), 1)
            as ttd_linehaul_95p,
        round(approx_percentile(ttd_dest_transit, 1, 0.95, 0.001), 1)
            as ttd_dest_transit_95p,
        round(approx_percentile(ttd_clearance, 1, 0.95, 0.001), 1)
            as ttd_clearance_95p,
        round(approx_percentile(ttd_lm_vendor, 1, 0.95, 0.001), 1)
            as ttd_lm_vendor_95p,
        round(approx_percentile(ttd_customer, 1, 0.90, 0.001), 1)
            as ttd_customer_90p,
        round(approx_percentile(ttd_pickup_delivered, 1, 0.90, 0.001), 1)
            as ttd_pickup_delivered_90p,
        round(approx_percentile(ttd_carrier, 1, 0.90, 0.001), 1)
            as ttd_carrier_90p,
        round(approx_percentile(ttd_linehaul, 1, 0.90, 0.001), 1)
            as ttd_linehaul_90p,
        round(approx_percentile(ttd_dest_transit, 1, 0.90, 0.001), 1)
            as ttd_dest_transit_90p,
        round(approx_percentile(ttd_clearance, 1, 0.90, 0.001), 1)
            as ttd_clearance_90p,
        round(approx_percentile(ttd_lm_vendor, 1, 0.90, 0.001), 1)
            as ttd_lm_vendor_90p,
        round(approx_percentile(ttd_customer, 1, 0.50, 0.001), 1)
            as ttd_customer_50p,
        round(approx_percentile(ttd_pickup_delivered, 1, 0.50, 0.001), 1)
            as ttd_pickup_delivered_50p,
        round(approx_percentile(ttd_carrier, 1, 0.50, 0.001), 1)
            as ttd_carrier_50p,
        round(approx_percentile(ttd_linehaul, 1, 0.50, 0.001), 1)
            as ttd_linehaul_50p,
        round(approx_percentile(ttd_dest_transit, 1, 0.50, 0.001), 1)
            as ttd_dest_transit_50p,
        round(approx_percentile(ttd_clearance, 1, 0.50, 0.001), 1)
            as ttd_clearance_50p,
        round(approx_percentile(ttd_lm_vendor, 1, 0.50, 0.001), 1)
            as ttd_lm_vendor_50p
    from parcel_level
    where sensitivity_types <> 2
    group by 1, 2, 3, 4, 5, 6, 7, 8, rollup(carrier_name, order_channel)

    union all

    select
        cast(
            format_datetime(
                from_unixtime(to_unixtime(current_timestamp) + 28800),
                'yyyy-MM-dd'
            ) as date
        ) as date_of_update,
        'parcel_level' as report_dimension,
        'monthly' as time_frame,
        cast(arrive_carrier_month as date) as arrive_carrier_date,
        country,
        gateway,
        shipping_state,
        is_124_channel,
        carrier_name,
        order_channel,
        max(channel_sensitivity_type) as channel_sensitivity_type,
        max(order_channel_name) as order_channel_name,
        max(service_level) as service_level,
        max(service_level_name) as service_level_name,
        count(distinct tracking_id_post) as order_cnt,
        sum(actual_weight_post) as total_weight,
        1.000 * sum(is_delivered) / count(*) as delivery_rate,
        1.000 * sum(is_on_time) / count(*) as ontime_rate,
        round(approx_percentile(ttd_customer, 1, 0.95, 0.001), 1)
            as ttd_customer_95p,
        round(approx_percentile(ttd_pickup_delivered, 1, 0.95, 0.001), 1)
            as ttd_pickup_delivered_95p,
        round(approx_percentile(ttd_carrier, 1, 0.95, 0.001), 1)
            as ttd_carrier_95p,
        round(approx_percentile(ttd_linehaul, 1, 0.95, 0.001), 1)
            as ttd_linehaul_95p,
        round(approx_percentile(ttd_dest_transit, 1, 0.95, 0.001), 1)
            as ttd_dest_transit_95p,
        round(approx_percentile(ttd_clearance, 1, 0.95, 0.001), 1)
            as ttd_clearance_95p,
        round(approx_percentile(ttd_lm_vendor, 1, 0.95, 0.001), 1)
            as ttd_lm_vendor_95p,
        round(approx_percentile(ttd_customer, 1, 0.90, 0.001), 1)
            as ttd_customer_90p,
        round(approx_percentile(ttd_pickup_delivered, 1, 0.90, 0.001), 1)
            as ttd_pickup_delivered_90p,
        round(approx_percentile(ttd_carrier, 1, 0.90, 0.001), 1)
            as ttd_carrier_90p,
        round(approx_percentile(ttd_linehaul, 1, 0.90, 0.001), 1)
            as ttd_linehaul_90p,
        round(approx_percentile(ttd_dest_transit, 1, 0.90, 0.001), 1)
            as ttd_dest_transit_90p,
        round(approx_percentile(ttd_clearance, 1, 0.90, 0.001), 1)
            as ttd_clearance_90p,
        round(approx_percentile(ttd_lm_vendor, 1, 0.90, 0.001), 1)
            as ttd_lm_vendor_90p,
        round(approx_percentile(ttd_customer, 1, 0.50, 0.001), 1)
            as ttd_customer_50p,
        round(approx_percentile(ttd_pickup_delivered, 1, 0.50, 0.001), 1)
            as ttd_pickup_delivered_50p,
        round(approx_percentile(ttd_carrier, 1, 0.50, 0.001), 1)
            as ttd_carrier_50p,
        round(approx_percentile(ttd_linehaul, 1, 0.50, 0.001), 1)
            as ttd_linehaul_50p,
        round(approx_percentile(ttd_dest_transit, 1, 0.50, 0.001), 1)
            as ttd_dest_transit_50p,
        round(approx_percentile(ttd_clearance, 1, 0.50, 0.001), 1)
            as ttd_clearance_50p,
        round(approx_percentile(ttd_lm_vendor, 1, 0.50, 0.001), 1)
            as ttd_lm_vendor_50p
    from parcel_level
    where sensitivity_types <> 2
    group by 1, 2, 3, 4, 5, 6, 7, 8, rollup(carrier_name, order_channel)

)

select
    date_of_update,
    report_dimension,
    time_frame,
    arrive_carrier_date,
    country,
    gateway,
    shipping_state,
    case
        when order_channel is null then 'all'
        else order_channel
    end as order_channel,
    case
        when order_channel is null or carrier_name is null then null
        else order_channel_name
    end as order_channel_name,
    is_124_channel,
    case
        when carrier_name is null then 'all'
        else carrier_name
    end as carrier_name,
    case
        when order_channel is null or carrier_name is null then null
        else service_level
    end as service_level,
    case
        when order_channel is null or carrier_name is null then null
        else channel_sensitivity_type
    end as sensitivity_type,
    order_cnt,
    total_weight,
    delivery_rate,
    ontime_rate,
    case
        when ttd_customer_95p = 9999 then null
        else ttd_customer_95p
    end as ttd_customer_95p,
    case
        when ttd_pickup_delivered_95p = 9999 then null
        else ttd_pickup_delivered_95p
    end as ttd_pickup_delivered_95p,
    case
        when ttd_carrier_95p = 9999 then null
        else ttd_carrier_95p
    end as ttd_carrier_95p,
    case
        when ttd_linehaul_95p = 9999 then null
        else ttd_linehaul_95p
    end as ttd_linehaul_95p,
    case
        when ttd_dest_transit_95p = 9999 then null
        else ttd_dest_transit_95p
    end as ttd_dest_transit_95p,
    case
        when ttd_clearance_95p = 9999 then null
        else ttd_clearance_95p
    end as ttd_clearance_95p,
    case
        when ttd_lm_vendor_95p = 9999 then null
        else ttd_lm_vendor_95p
    end as ttd_lm_vendor_95p,
    case
        when ttd_customer_90p = 9999 then null
        else ttd_customer_90p
    end as ttd_customer_90p,
    case
        when ttd_pickup_delivered_90p = 9999 then null
        else ttd_pickup_delivered_90p
    end as ttd_pickup_delivered_90p,
    case
        when ttd_carrier_90p = 9999 then null
        else ttd_carrier_90p
    end as ttd_carrier_90p,
    case
        when ttd_linehaul_90p = 9999 then null
        else ttd_linehaul_90p
    end as ttd_linehaul_90p,
    case
        when ttd_dest_transit_90p = 9999 then null
        else ttd_dest_transit_90p
    end as ttd_dest_transit_90p,
    case
        when ttd_clearance_90p = 9999 then null
        else ttd_clearance_90p
    end as ttd_clearance_90p,
    case
        when ttd_lm_vendor_90p = 9999 then null
        else ttd_lm_vendor_90p
    end as ttd_lm_vendor_90p,
    case
        when ttd_customer_50p = 9999 then null
        else ttd_customer_50p
    end as ttd_customer_50p,
    case
        when ttd_pickup_delivered_50p = 9999 then null
        else ttd_pickup_delivered_50p
    end as ttd_pickup_delivered_50p,
    case
        when ttd_carrier_50p = 9999 then null
        else ttd_carrier_50p
    end as ttd_carrier_50p,
    case
        when ttd_linehaul_50p = 9999 then null
        else ttd_linehaul_50p
    end as ttd_linehaul_50p,
    case
        when ttd_dest_transit_50p = 9999 then null
        else ttd_dest_transit_50p
    end as ttd_dest_transit_50p,
    case
        when ttd_clearance_50p = 9999 then null
        else ttd_clearance_50p
    end as ttd_clearance_50p,
    case
        when ttd_lm_vendor_50p = 9999 then null
        else ttd_lm_vendor_50p
    end as ttd_lm_vendor_50p
from result
