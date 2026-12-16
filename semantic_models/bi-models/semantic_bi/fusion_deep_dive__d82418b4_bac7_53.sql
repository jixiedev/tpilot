{{ config(materialized='view') }}

{#
  Tableau logical view: Logistics / Local Pickup Store Weekly Scan Review /
  Fact Trans. Implements catalog view.sql over four Hive refs.

  Grain: one distinct row per view.sql output column tuple after
  fact_trans_detail LEFT JOIN wishpost (max dt snapshot) LEFT JOIN
  merch_fusion_order_detail LEFT JOIN wl_all_store_packages, matching
  Custom SQL GROUP BY 1..16.

  Baked filters (population):
    - wishpost.delivery_program = 'Fusion'
    - fact_trans_detail.state NOT IN (0, 4, 10)
    - wishpost dt = max(dt) snapshot (avoid multi-partition double-count)

  Extract windows left as query-time filters (see YAML config.meta):
    - a.time >= to_unixtime(date_add('day', -100, current_date))
    - a.order_time >= to_unixtime(date_add('day', -100, current_date))

  Calculated scan / TTD / country dimensions materialize catalog
  bound_formula logic at row grain. Tableau FIXED LOD Pass/Fail and
  store-week rate metrics are query-time / parity-noted (not FIXED here).

  Source catalog:
  semantic_layer/prompts/src/tableau/logistics/local_pickup_store_weekly_scan_review/fusion_deep_dive__d82418b4_bac7_53.json
#}

with wishpost_latest as (

    select
        w.tracking_id,
        w.tracking_id_post,
        w.delivery_program,
        w.order_channel_post,
        w.order_channel,
        w.delivered_ts,
        w.last_mile_carrier,
        w.last_mile_tracking_id,
        w.is_124_order,
        w.registered_post,
        w.registered,
        w.warehouse_delivered_ts,
        w.arrive_dest_country_ts,
        w.arrive_warehouse_ts,
        w.depart_warehouse_ts,
        w.gmv
    from {{ ref('wishpost_order_clean_full_cycle') }} as w
    where w.dt in (
        select max(w2.dt)
        from {{ ref('wishpost_order_clean_full_cycle') }} as w2
    )

),

base as (

    select
        coalesce(
            cast(from_unixtime(b.delivered_ts) as date),
            cast(from_unixtime(a.delivered) as date)
        ) as delivered_ts,
        m.store_id,
        cast(from_unixtime(a.confirmed_shipped) as date) as confirmed_shipped,
        cast(from_unixtime(b.warehouse_delivered_ts) as date)
            as warehouse_delivered_ts,
        cast(from_unixtime(b.arrive_warehouse_ts) as date)
            as arrive_warehouse_ts,
        cast(from_unixtime(b.depart_warehouse_ts) as date)
            as depart_warehouse_ts,
        cast(from_unixtime(b.arrive_dest_country_ts) as date)
            as arrive_dest_country_ts,
        date_add(
            'day',
            a.max_shipping_time_shown,
            date(from_unixtime(a.released_to_merchant_time))
        ) as estimated_delivery_time,
        case
            when a.qty_refunded > 0 then 'Refunded'
            else 'Non_Refunded'
        end as refund_flag,
        a.shipping_country,
        cast(from_unixtime(f.checkpoint_23_ts) as date) as arrived_at_store,
        cast(from_unixtime(f.store_scan_time) as date) as scanned_at_store,
        cast(from_unixtime(f.picked_up_time) as date) as customer_pickup,
        a.c_transaction_id,
        a.m_transaction_id as orders,
        cast(from_unixtime(a.transaction_time) as date) as transaction_date
    from {{ ref('fact_trans_detail') }} as a
    left join wishpost_latest as b
        on a.tracking_id = b.tracking_id
    left join {{ ref('merch_fusion_order_detail') }} as f
        on a.m_transaction_id = f.m_transaction_id
    left join {{ ref('wl_all_store_packages') }} as m
        on a.c_transaction_id = m.transaction_id
    where b.delivery_program = 'Fusion'
      and a.state not in (0, 4, 10)
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16

)

select
    -- surrogate for MetricFlow primary entity (view grain)
    concat(
        coalesce(cast(base.c_transaction_id as varchar), ''),
        '|',
        coalesce(cast(base.orders as varchar), ''),
        '|',
        coalesce(cast(base.store_id as varchar), ''),
        '|',
        coalesce(cast(base.delivered_ts as varchar), ''),
        '|',
        coalesce(cast(base.scanned_at_store as varchar), ''),
        '|',
        coalesce(cast(base.arrived_at_store as varchar), ''),
        '|',
        coalesce(cast(base.customer_pickup as varchar), ''),
        '|',
        coalesce(cast(base.confirmed_shipped as varchar), ''),
        '|',
        coalesce(cast(base.transaction_date as varchar), ''),
        '|',
        coalesce(cast(base.shipping_country as varchar), ''),
        '|',
        coalesce(base.refund_flag, '')
    ) as fact_trans_row_id,

    base.delivered_ts,
    base.store_id,
    base.confirmed_shipped,
    base.warehouse_delivered_ts,
    base.arrive_warehouse_ts,
    base.depart_warehouse_ts,
    base.arrive_dest_country_ts,
    base.estimated_delivery_time,
    base.refund_flag,
    base.shipping_country,
    base.arrived_at_store,
    base.scanned_at_store,
    base.customer_pickup,
    base.c_transaction_id,
    base.orders,
    base.transaction_date,

    -- Delivered to Store = coalesce(arrived_at_store, delivered_ts)
    coalesce(base.arrived_at_store, base.delivered_ts) as delivered_to_store,

    -- Delivery / transaction week starts (Trino week = Monday)
    cast(date_trunc('week', base.delivered_ts) as date) as delivery_week,
    cast(date_trunc('week', base.transaction_date) as date) as transaction_week,

    -- date filter = weeks between delivered date and today
    date_diff('week', date(base.delivered_ts), current_date) as date_filter,

    case
        when date_diff('week', date(base.delivered_ts), current_date) = 0
            then 'Week in Progress'
        when date_diff('week', date(base.delivered_ts), current_date) = 1
            then 'Last Closed Week'
        when date_diff('week', date(base.delivered_ts), current_date) = 2
            then 'Prior Closed Week'
        when date_diff('week', date(base.delivered_ts), current_date) > 2
            then 'GT 2 weeks ago'
    end as current_week_flag,

    concat(
        coalesce(cast(base.store_id as varchar), ''),
        cast(date_trunc('week', base.delivered_ts) as varchar)
    ) as unique_store_id,

    -- Days For Store to Scan (int; forced 0 when scan before delivered_to_store)
    case
        when base.scanned_at_store is null then null
        when base.scanned_at_store
            < coalesce(base.arrived_at_store, base.delivered_ts)
            then 0
        else date_diff(
            'day',
            coalesce(base.arrived_at_store, base.delivered_ts),
            base.scanned_at_store
        )
    end as days_for_store_to_scan,

    cast(
        case
            when base.scanned_at_store is null then null
            when base.scanned_at_store
                < coalesce(base.arrived_at_store, base.delivered_ts)
                then 0
            else date_diff(
                'day',
                coalesce(base.arrived_at_store, base.delivered_ts),
                base.scanned_at_store
            )
        end as varchar
    ) as days_for_store_to_scan_str,

    cast(
        date_diff(
            'day',
            coalesce(base.arrived_at_store, base.delivered_ts),
            base.scanned_at_store
        ) as varchar
    ) as neg_days,

    date_diff(
        'day', base.transaction_date, base.confirmed_shipped
    ) as days_to_ship,

    case
        when date_diff(
            'day', base.transaction_date, base.confirmed_shipped
        ) < 8 then '7 or less days'
        when date_diff(
            'day', base.transaction_date, base.confirmed_shipped
        ) < 13 then '8-12 days'
        else 'Over 13 days'
    end as days_to_ship_bucket,

    case
        when date_diff(
            'day', base.transaction_date, base.arrive_warehouse_ts
        ) > 12 then 'Greater Than 12 Days'
        else 'Less Than 12 Days'
    end as days_to_warehouse_flag,

    date_diff(
        'day', base.transaction_date, base.delivered_ts
    ) as ttd_days,

    date_diff(
        'day', base.transaction_date, base.delivered_ts
    ) as delivered_ttd_days,

    case
        when date_diff(
            'day', base.transaction_date, base.delivered_ts
        ) < 8 then 'Within a Week'
        when date_diff(
            'day', base.transaction_date, base.delivered_ts
        ) < 15 then '1-2 Weeks'
        when date_diff(
            'day', base.transaction_date, base.delivered_ts
        ) < 22 then '2-3 Weeks'
        when date_diff(
            'day', base.transaction_date, base.delivered_ts
        ) < 29 then '3-4 Weeks'
        else 'Over 4 Weeks'
    end as delivered_ttd_bucket,

    date_diff(
        'day',
        base.transaction_date,
        coalesce(base.arrived_at_store, base.delivered_ts)
    ) as days_to_deliver_to_store,

    date_diff(
        'day',
        coalesce(base.arrived_at_store, base.delivered_ts),
        base.scanned_at_store
    ) as days_for_store_to_scan_raw,

    date_diff(
        'day', base.scanned_at_store, base.customer_pickup
    ) as days_for_customer_pickup,

    date_diff(
        'day', base.transaction_date, base.arrive_warehouse_ts
    ) as days_to_warehouse,

    date_diff(
        'day', base.delivered_ts, base.estimated_delivery_time
    ) as promise_and_delivery_variance,

    case
        when base.scanned_at_store is null then 'No Scan At Store'
        else 'Scanned at Store'
    end as scanned_at_store_flag,

    case
        when base.scanned_at_store is null then 'No Scan At Store'
        when (
            case
                when base.scanned_at_store
                    < coalesce(base.arrived_at_store, base.delivered_ts)
                    then 0
                else date_diff(
                    'day',
                    coalesce(base.arrived_at_store, base.delivered_ts),
                    base.scanned_at_store
                )
            end
        ) = 0 then 'Same Day Scan'
        when (
            case
                when base.scanned_at_store
                    < coalesce(base.arrived_at_store, base.delivered_ts)
                    then 0
                else date_diff(
                    'day',
                    coalesce(base.arrived_at_store, base.delivered_ts),
                    base.scanned_at_store
                )
            end
        ) = 1 then '1 Day Scan'
        when (
            case
                when base.scanned_at_store
                    < coalesce(base.arrived_at_store, base.delivered_ts)
                    then 0
                else date_diff(
                    'day',
                    coalesce(base.arrived_at_store, base.delivered_ts),
                    base.scanned_at_store
                )
            end
        ) < 7 then '2-7 Days to Scan'
        else 'More Than 7 Days to Scan'
    end as scanned_at_store_tier,

    case
        when base.scanned_at_store is null
            then 'No Scan or 3 or more days Month Rate'
        when (
            case
                when base.scanned_at_store
                    < coalesce(base.arrived_at_store, base.delivered_ts)
                    then 0
                else date_diff(
                    'day',
                    coalesce(base.arrived_at_store, base.delivered_ts),
                    base.scanned_at_store
                )
            end
        ) in (0, 1, 2) then 'Less Than 2 Days to Scan Monthly Rate'
        else 'No Scan or 3 or more days Month Rate'
    end as scanned_at_store_tier_monthly,

    -- row-level flags for scan-timing measures
    case
        when base.scanned_at_store is null then 0
        when (
            case
                when base.scanned_at_store
                    < coalesce(base.arrived_at_store, base.delivered_ts)
                    then 0
                else date_diff(
                    'day',
                    coalesce(base.arrived_at_store, base.delivered_ts),
                    base.scanned_at_store
                )
            end
        ) <= 2 then 1
        else 0
    end as is_2_or_less_days_to_scan,

    case
        when base.scanned_at_store is null then 1
        when coalesce(base.arrived_at_store, base.delivered_ts)
            > base.scanned_at_store then 0
        when date_diff(
            'day',
            coalesce(base.arrived_at_store, base.delivered_ts),
            base.scanned_at_store
        ) >= 3 then 1
        else 0
    end as is_3_or_more_days_to_scan,

    case
        when base.shipping_country in (
            'BR', 'CL'
        ) then 3
        else 5
    end as order_threshold_step_1,

    case
        when base.shipping_country in (
            'US', 'GB', 'DE', 'FR', 'CA', 'IT', 'MX', 'BR'
        ) then base.shipping_country
        else 'ROW'
    end as key_destination_country,

        case base.shipping_country
            when 'AF' then 'Afghanistan'
            when 'AL' then 'Albania'
            when 'DZ' then 'Algeria'
            when 'AD' then 'Andorra'
            when 'AI' then 'Anguilla'
            when 'AG' then 'Antigua and Barbuda'
            when 'AR' then 'Argentina'
            when 'AM' then 'Armenia'
            when 'AW' then 'Aruba'
            when 'AU' then 'Australia'
            when 'AT' then 'Austria'
            when 'AZ' then 'Azerbaijan'
            when 'BS' then 'Bahamas'
            when 'BH' then 'Bahrain'
            when 'BD' then 'Bangladesh'
            when 'BB' then 'Barbados'
            when 'BE' then 'Belgium'
            when 'BZ' then 'Belize'
            when 'BM' then 'Bermuda'
            when 'BT' then 'Bhutan'
            when 'BO' then 'Bolivia'
            when 'BA' then 'Bosnia and Herzegovina'
            when 'BW' then 'Botswana'
            when 'BR' then 'Brazil'
            when 'VG' then 'British Virgin Islands'
            when 'BG' then 'Bulgaria'
            when 'KH' then 'Cambodia'
            when 'CM' then 'Cameroon'
            when 'CA' then 'Canada'
            when 'KY' then 'Cayman Islands'
            when 'CL' then 'Chile'
            when 'CN' then 'China'
            when 'CO' then 'Colombia'
            when 'CR' then 'Costa Rica'
            when 'HR' then 'Croatia'
            when 'CY' then 'Cyprus'
            when 'CZ' then 'Czech Republic'
            when 'DK' then 'Denmark'
            when 'DM' then 'Dominica'
            when 'DO' then 'Dominican Republic'
            when 'EC' then 'Ecuador'
            when 'EG' then 'Egypt'
            when 'SV' then 'El Salvador'
            when 'EE' then 'Estonia'
            when 'FJ' then 'Fiji'
            when 'FI' then 'Finland'
            when 'FR' then 'France'
            when 'GA' then 'Gabon'
            when 'GE' then 'Georgia'
            when 'DE' then 'Germany'
            when 'GH' then 'Ghana'
            when 'GI' then 'Gibraltar'
            when 'GR' then 'Greece'
            when 'GD' then 'Grenada'
            when 'GP' then 'Guadeloupe'
            when 'GU' then 'Guam'
            when 'GT' then 'Guatemala'
            when 'GG' then 'Guernsey'
            when 'GY' then 'Guyana'
            when 'HN' then 'Honduras'
            when 'HK' then 'Hong Kong'
            when 'HU' then 'Hungary'
            when 'IS' then 'Iceland'
            when 'IN' then 'India'
            when 'ID' then 'Indonesia'
            when 'IE' then 'Ireland'
            when 'IL' then 'Israel'
            when 'IT' then 'Italy'
            when 'JM' then 'Jamaica'
            when 'JP' then 'Japan'
            when 'JE' then 'Jersey'
            when 'JO' then 'Jordan'
            when 'KZ' then 'Kazakhstan'
            when 'KE' then 'Kenya'
            when 'KR' then 'Korea'
            when 'KW' then 'Kuwait'
            when 'KG' then 'Kyrgyzstan'
            when 'LA' then 'Lao Peoples Democratic Republic'
            when 'LV' then 'Latvia'
            when 'LB' then 'Lebanon'
            when 'LI' then 'Liechtenstein'
            when 'LT' then 'Lithuania'
            when 'LU' then 'Luxembourg'
            when 'MK' then 'Macedonia'
            when 'MG' then 'Madagascar'
            when 'MY' then 'Malaysia'
            when 'MV' then 'Maldives'
            when 'MT' then 'Malta'
            when 'MU' then 'Mauritius'
            when 'MX' then 'Mexico'
            when 'MD' then 'Moldova'
            when 'MC' then 'Monaco'
            when 'MN' then 'Mongolia'
            when 'ME' then 'Montenegro'
            when 'MS' then 'Montserrat'
            when 'MA' then 'Morocco'
            when 'MZ' then 'Mozambique'
            when 'MM' then 'Myanmar'
            when 'NA' then 'Namibia'
            when 'NP' then 'Nepal'
            when 'NL' then 'Netherlands'
            when 'NC' then 'New Caledonia'
            when 'NZ' then 'New Zealand'
            when 'NI' then 'Nicaragua'
            when 'NG' then 'Nigeria'
            when 'NU' then 'Niue'
            when 'NO' then 'Norway'
            when 'OM' then 'Oman'
            when 'PK' then 'Pakistan'
            when 'PA' then 'Panama'
            when 'PY' then 'Paraguay'
            when 'PE' then 'Peru'
            when 'PH' then 'Philippines'
            when 'PL' then 'Poland'
            when 'PT' then 'Portugal'
            when 'PR' then 'Puerto Rico'
            when 'QA' then 'Qatar'
            when 'RE' then 'Reunion'
            when 'RO' then 'Romania'
            when 'RU' then 'Russia'
            when 'SH' then 'Saint Helena'
            when 'LC' then 'Saint Lucia'
            when 'SM' then 'San Marino'
            when 'SA' then 'Saudi Arabia'
            when 'SN' then 'Senegal'
            when 'RS' then 'Serbia'
            when 'SC' then 'Seychelles'
            when 'SG' then 'Singapore'
            when 'SX' then 'Netherlands'
            when 'SK' then 'Slovakia'
            when 'SI' then 'Slovenia'
            when 'ZA' then 'South Africa'
            when 'ES' then 'Spain'
            when 'LK' then 'Sri Lanka'
            when 'SR' then 'Suriname'
            when 'SZ' then 'Swaziland'
            when 'SE' then 'Sweden'
            when 'CH' then 'Switzerland'
            when 'TW' then 'Taiwan'
            when 'TH' then 'Thailand'
            when 'TO' then 'Tonga'
            when 'TT' then 'Trinidad and Tobago'
            when 'TN' then 'Tunisia'
            when 'TR' then 'Turkey'
            when 'TV' then 'Tuvalu'
            when 'UG' then 'Uganda'
            when 'UA' then 'Ukraine'
            when 'AE' then 'United Arab Emirates'
            when 'GB' then 'United Kingdom'
            when 'US' then 'United States'
            when 'VI' then 'US Virgin Islands'
            when 'UY' then 'Uruguay'
            when 'UZ' then 'Uzbekistan'
            when 'VU' then 'Vanuatu'
            when 'VE' then 'Venezuela'
            when 'VN' then 'Vietnam'
            when 'ZM' then 'Zambia'
            when 'ZW' then 'Zimbabwe'
            when 'AS' then 'American Samoa'
            when 'AO' then 'Angola'
            when 'AQ' then 'Antarctica'
            when 'BY' then 'Belarus'
            when 'BJ' then 'Benin'
            when 'IO' then 'British Indian Ocean Territory'
            when 'BN' then 'Brunei'
            when 'BF' then 'Burkina Faso'
            when 'BI' then 'Burundi'
            when 'CV' then 'Cape Verde'
            when 'CF' then 'Central African Republic'
            when 'TD' then 'Chad'
            when 'CX' then 'Christmas Island'
            when 'CC' then 'Cocos Islands'
            when 'KM' then 'Comoros'
            when 'CK' then 'Cook Islands'
            when 'CU' then 'Cuba'
            when 'CW' then 'Curacao'
            when 'CD' then 'Democratic Republic of the Congo'
            when 'DJ' then 'Djibouti'
            when 'TL' then 'East Timor'
            when 'GQ' then 'Equatorial Guinea'
            when 'ER' then 'Eritrea'
            when 'ET' then 'Ethiopia'
            when 'FK' then 'Falkland Islands'
            when 'FO' then 'Faroe Islands'
            when 'PF' then 'French Polynesia'
            when 'GM' then 'Gambia'
            when 'GL' then 'Greenland'
            when 'GN' then 'Guinea'
            when 'GW' then 'Guinea-Bissau'
            when 'HT' then 'Haiti'
            when 'IR' then 'Iran'
            when 'IQ' then 'Iraq'
            when 'IM' then 'Isle of Man'
            when 'CI' then 'Ivory Coast'
            when 'KI' then 'Kiribati'
            when 'XK' then 'Kosovo'
            when 'LS' then 'Lesotho'
            when 'LR' then 'Liberia'
            when 'LY' then 'Libya'
            when 'MO' then 'Macau'
            when 'MW' then 'Malawi'
            when 'ML' then 'Mali'
            when 'MH' then 'Marshall Islands'
            when 'MR' then 'Mauritania'
            when 'YT' then 'Mayotte'
            when 'FM' then 'Micronesia'
            when 'NR' then 'Nauru'
            when 'AN' then 'Netherlands Antilles'
            when 'NE' then 'Niger'
            when 'KP' then 'North Korea'
            when 'MP' then 'Northern Mariana Islands'
            when 'PW' then 'Palau'
            when 'PS' then 'Palestine'
            when 'PG' then 'Papua New Guinea'
            when 'PN' then 'Pitcairn'
            when 'CG' then 'Republic of the Congo'
            when 'RW' then 'Rwanda'
            when 'BL' then 'Saint Barthelemy'
            when 'KN' then 'Saint Kitts and Nevis'
            when 'MF' then 'Saint Martin'
            when 'PM' then 'Saint Pierre and Miquelon'
            when 'VC' then 'Saint Vincent and the Grenadines'
            when 'WS' then 'Samoa'
            when 'ST' then 'Sao Tome and Principe'
            when 'SL' then 'Sierra Leone'
            when 'SB' then 'Solomon Islands'
            when 'SO' then 'Somalia'
            when 'SS' then 'South Sudan'
            when 'SD' then 'Sudan'
            when 'SJ' then 'Svalbard and Jan Mayen'
            when 'SY' then 'Syria'
            when 'TJ' then 'Tajikistan'
            when 'TZ' then 'Tanzania'
            when 'TG' then 'Togo'
            when 'TK' then 'Tokelau'
            when 'TM' then 'Turkmenistan'
            when 'TC' then 'Turks and Caicos Islands'
            when 'VA' then 'Vatican'
            when 'WF' then 'Wallis and Futuna'
            when 'EH' then 'Western Sahara'
            when 'YE' then 'Yemen'
            when 'UK' then 'United Kingdom'
            else 'Other'
        end as destination_country_name,

        case base.shipping_country
            when 'AF' then 'Staying'
            when 'AL' then 'Staying'
            when 'DZ' then 'Exiting'
            when 'AD' then 'Staying'
            when 'AI' then 'Exiting'
            when 'AG' then 'Exiting'
            when 'AR' then 'Staying'
            when 'AM' then 'Exiting'
            when 'AW' then 'Exiting'
            when 'AU' then 'Staying'
            when 'AT' then 'Staying'
            when 'AZ' then 'Exiting'
            when 'BS' then 'Exiting'
            when 'BH' then 'Exiting'
            when 'BD' then 'Exiting'
            when 'BB' then 'Exiting'
            when 'BE' then 'Staying'
            when 'BZ' then 'Exiting'
            when 'BM' then 'Exiting'
            when 'BT' then 'Exiting'
            when 'BO' then 'Exiting'
            when 'BA' then 'Staying'
            when 'BW' then 'Exiting'
            when 'BR' then 'Staying'
            when 'VG' then 'Exiting'
            when 'BG' then 'Staying'
            when 'KH' then 'Exiting'
            when 'CM' then 'Staying'
            when 'CA' then 'Staying'
            when 'KY' then 'Exiting'
            when 'CL' then 'Staying'
            when 'CN' then 'Staying'
            when 'CO' then 'Staying'
            when 'CR' then 'Staying'
            when 'HR' then 'Staying'
            when 'CY' then 'Exiting'
            when 'CZ' then 'Staying'
            when 'DK' then 'Staying'
            when 'DM' then 'Exiting'
            when 'DO' then 'Exiting'
            when 'EC' then 'Exiting'
            when 'EG' then 'Exiting'
            when 'SV' then 'Exiting'
            when 'EE' then 'Staying'
            when 'FJ' then 'Exiting'
            when 'FI' then 'Staying'
            when 'FR' then 'Staying'
            when 'GA' then 'Exiting'
            when 'GE' then 'Exiting'
            when 'DE' then 'Staying'
            when 'GH' then 'Exiting'
            when 'GI' then 'Staying'
            when 'GR' then 'Staying'
            when 'GD' then 'Exiting'
            when 'GP' then 'Staying'
            when 'GU' then 'Staying'
            when 'GT' then 'Exiting'
            when 'GG' then 'Staying'
            when 'GY' then 'Exiting'
            when 'HN' then 'Exiting'
            when 'HK' then 'Staying'
            when 'HU' then 'Staying'
            when 'IS' then 'Staying'
            when 'IN' then 'Exiting'
            when 'ID' then 'Exiting'
            when 'IE' then 'Staying'
            when 'IL' then 'Staying'
            when 'IT' then 'Staying'
            when 'JM' then 'Exiting'
            when 'JP' then 'Staying'
            when 'JE' then 'Staying'
            when 'JO' then 'Exiting'
            when 'KZ' then 'Exiting'
            when 'KE' then 'Exiting'
            when 'KR' then 'Staying'
            when 'KW' then 'Exiting'
            when 'KG' then 'Exiting'
            when 'LA' then 'Staying'
            when 'LV' then 'Staying'
            when 'LB' then 'Staying'
            when 'LI' then 'Staying'
            when 'LT' then 'Staying'
            when 'LU' then 'Staying'
            when 'MK' then 'Staying'
            when 'MG' then 'Staying'
            when 'MY' then 'Exiting'
            when 'MV' then 'Exiting'
            when 'MT' then 'Staying'
            when 'MU' then 'Exiting'
            when 'MX' then 'Staying'
            when 'MD' then 'Staying'
            when 'MC' then 'Staying'
            when 'MN' then 'Exiting'
            when 'ME' then 'Staying'
            when 'MS' then 'Exiting'
            when 'MA' then 'Exiting'
            when 'MZ' then 'Staying'
            when 'MM' then 'Exiting'
            when 'NA' then 'Exiting'
            when 'NP' then 'Exiting'
            when 'NL' then 'Staying'
            when 'NC' then 'Staying'
            when 'NZ' then 'Staying'
            when 'NI' then 'Exiting'
            when 'NG' then 'Exiting'
            when 'NU' then 'Exiting'
            when 'NO' then 'Staying'
            when 'OM' then 'Exiting'
            when 'PK' then 'Exiting'
            when 'PA' then 'Exiting'
            when 'PY' then 'Exiting'
            when 'PE' then 'Staying'
            when 'PH' then 'Exiting'
            when 'PL' then 'Staying'
            when 'PT' then 'Staying'
            when 'PR' then 'Staying'
            when 'QA' then 'Exiting'
            when 'RE' then 'Exiting'
            when 'RO' then 'Staying'
            when 'RU' then 'Exiting'
            when 'SH' then 'Exiting'
            when 'LC' then 'Exiting'
            when 'SM' then 'Staying'
            when 'SA' then 'Exiting'
            when 'SN' then 'Staying'
            when 'RS' then 'Staying'
            when 'SC' then 'Exiting'
            when 'SG' then 'Staying'
            when 'SX' then 'Staying'
            when 'SK' then 'Staying'
            when 'SI' then 'Staying'
            when 'ZA' then 'Staying'
            when 'ES' then 'Staying'
            when 'LK' then 'Exiting'
            when 'SR' then 'Exiting'
            when 'SZ' then 'Exiting'
            when 'SE' then 'Staying'
            when 'CH' then 'Staying'
            when 'TW' then 'Exiting'
            when 'TH' then 'Exiting'
            when 'TO' then 'Exiting'
            when 'TT' then 'Exiting'
            when 'TN' then 'Exiting'
            when 'TR' then 'Exiting'
            when 'TV' then 'Staying'
            when 'UG' then 'Staying'
            when 'UA' then 'Staying'
            when 'AE' then 'Exiting'
            when 'GB' then 'Staying'
            when 'US' then 'Staying'
            when 'VI' then 'Staying'
            when 'UY' then 'Exiting'
            when 'UZ' then 'Exiting'
            when 'VU' then 'Staying'
            when 'VE' then 'Exiting'
            when 'VN' then 'Exiting'
            when 'ZM' then 'Exiting'
            when 'ZW' then 'Staying'
            else base.shipping_country
        end as destination_country_staying_exiting,

        case base.shipping_country
            when 'BW' then 'Africa'
            when 'CM' then 'Africa'
            when 'DZ' then 'Africa'
            when 'EG' then 'Africa'
            when 'GA' then 'Africa'
            when 'GH' then 'Africa'
            when 'KE' then 'Africa'
            when 'MA' then 'Africa'
            when 'MG' then 'Africa'
            when 'MU' then 'Africa'
            when 'MZ' then 'Africa'
            when 'NA' then 'Africa'
            when 'NG' then 'Africa'
            when 'RE' then 'Africa'
            when 'SC' then 'Africa'
            when 'SH' then 'Africa'
            when 'SN' then 'Africa'
            when 'SZ' then 'Africa'
            when 'TN' then 'Africa'
            when 'UG' then 'Africa'
            when 'ZA' then 'Africa'
            when 'ZM' then 'Africa'
            when 'ZW' then 'Africa'
            when 'AE' then 'Asia'
            when 'AF' then 'Asia'
            when 'AM' then 'Asia'
            when 'BD' then 'Asia'
            when 'BH' then 'Asia'
            when 'BT' then 'Asia'
            when 'CN' then 'Asia'
            when 'HK' then 'Asia'
            when 'ID' then 'Asia'
            when 'IL' then 'Asia'
            when 'IN' then 'Asia'
            when 'JO' then 'Asia'
            when 'JP' then 'Asia'
            when 'KG' then 'Asia'
            when 'KH' then 'Asia'
            when 'KR' then 'Asia'
            when 'KW' then 'Asia'
            when 'LA' then 'Asia'
            when 'LB' then 'Asia'
            when 'LK' then 'Asia'
            when 'MM' then 'Asia'
            when 'MN' then 'Asia'
            when 'MV' then 'Asia'
            when 'MY' then 'Asia'
            when 'NP' then 'Asia'
            when 'OM' then 'Asia'
            when 'PH' then 'Asia'
            when 'PK' then 'Asia'
            when 'QA' then 'Asia'
            when 'SA' then 'Asia'
            when 'SG' then 'Asia'
            when 'TH' then 'Asia'
            when 'TW' then 'Asia'
            when 'UZ' then 'Asia'
            when 'VN' then 'Asia'
            when 'AD' then 'Europe'
            when 'AL' then 'Europe'
            when 'AT' then 'Europe'
            when 'AZ' then 'Europe'
            when 'BA' then 'Europe'
            when 'BE' then 'Europe'
            when 'BG' then 'Europe'
            when 'CH' then 'Europe'
            when 'CY' then 'Europe'
            when 'CZ' then 'Europe'
            when 'DE' then 'Europe'
            when 'DK' then 'Europe'
            when 'EE' then 'Europe'
            when 'ES' then 'Europe'
            when 'FI' then 'Europe'
            when 'FR' then 'Europe'
            when 'GB' then 'Europe'
            when 'GE' then 'Europe'
            when 'GG' then 'Europe'
            when 'GI' then 'Europe'
            when 'GR' then 'Europe'
            when 'HR' then 'Europe'
            when 'HU' then 'Europe'
            when 'IE' then 'Europe'
            when 'IS' then 'Europe'
            when 'IT' then 'Europe'
            when 'JE' then 'Europe'
            when 'KZ' then 'Europe'
            when 'LI' then 'Europe'
            when 'LT' then 'Europe'
            when 'LU' then 'Europe'
            when 'LV' then 'Europe'
            when 'MC' then 'Europe'
            when 'MD' then 'Europe'
            when 'ME' then 'Europe'
            when 'MK' then 'Europe'
            when 'MT' then 'Europe'
            when 'NL' then 'Europe'
            when 'NO' then 'Europe'
            when 'PL' then 'Europe'
            when 'PT' then 'Europe'
            when 'RO' then 'Europe'
            when 'RS' then 'Europe'
            when 'RU' then 'Europe'
            when 'SE' then 'Europe'
            when 'SI' then 'Europe'
            when 'SK' then 'Europe'
            when 'SM' then 'Europe'
            when 'TR' then 'Europe'
            when 'UA' then 'Europe'
            when 'AG' then 'North America'
            when 'AI' then 'North America'
            when 'AW' then 'North America'
            when 'BB' then 'North America'
            when 'BM' then 'North America'
            when 'BS' then 'North America'
            when 'BZ' then 'North America'
            when 'CA' then 'North America'
            when 'CR' then 'North America'
            when 'DM' then 'North America'
            when 'DO' then 'North America'
            when 'GD' then 'North America'
            when 'GP' then 'North America'
            when 'GT' then 'North America'
            when 'HN' then 'North America'
            when 'JM' then 'North America'
            when 'KY' then 'North America'
            when 'LC' then 'North America'
            when 'MS' then 'North America'
            when 'MX' then 'North America'
            when 'NI' then 'North America'
            when 'PA' then 'North America'
            when 'PR' then 'North America'
            when 'SV' then 'North America'
            when 'SX' then 'North America'
            when 'TT' then 'North America'
            when 'US' then 'North America'
            when 'VG' then 'North America'
            when 'VI' then 'North America'
            when 'AU' then 'Australia'
            when 'FJ' then 'Oceania'
            when 'GU' then 'Oceania'
            when 'NC' then 'Oceania'
            when 'NU' then 'Oceania'
            when 'NZ' then 'Oceania'
            when 'TO' then 'Oceania'
            when 'TV' then 'Oceania'
            when 'VU' then 'Oceania'
            when 'AR' then 'South America'
            when 'BO' then 'South America'
            when 'BR' then 'South America'
            when 'CL' then 'South America'
            when 'CO' then 'South America'
            when 'EC' then 'South America'
            when 'GY' then 'South America'
            when 'PE' then 'South America'
            when 'PY' then 'South America'
            when 'SR' then 'South America'
            when 'UY' then 'South America'
            when 'VE' then 'South America'
            else base.shipping_country
        end as destination_region

from base
