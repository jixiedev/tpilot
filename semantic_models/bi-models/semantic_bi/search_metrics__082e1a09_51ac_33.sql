{{ config(materialized='view') }}

{#
  Tableau logical view: Consumer Data / Search Main Dash / Custom SQL Query.
  Grain: one row per (dt, country_code, client, user_type, gender, source,
  feed_type) with summed funnel / position / GMV measures.
  Implements catalog view.sql over hive search.daily_impression_context via
  ref(). feed_type here follows the Tableau CASE (tid / category_id / feed_id),
  not the Hive wrapper's tid-only feed_type. The Custom SQL 60-day lookback
  (dt >= Pacific today - 60 days) is left as a query-time filter.
#}

select
    concat(
        cast(dic.dt as varchar),
        '|',
        coalesce(dic.country_code, ''),
        '|',
        coalesce(
            case when dic.client is null then 'Other' else dic.client end,
            ''
        ),
        '|',
        coalesce(
            case
                when dic.request_time - from_base(substr(dic.uid, 1, 8), 16)
                    <= 86400 * 7
                then 'New'
                else 'Existing'
            end,
            ''
        ),
        '|',
        coalesce(
            case
                when dic.gender = '1' then 'Male'
                when dic.gender = '2' then 'Female'
                else 'Unknown'
            end,
            ''
        ),
        '|',
        coalesce(dic.source, ''),
        '|',
        coalesce(
            case
                when dic.tid in (1713, 266) or dic.category_id = 'latest'
                then 'LatestFeed'
                when dic.tid in (213, 1583) then 'RelatedFeed'
                when dic.tid in (234, 235, 353) then 'SearchFeed'
                when dic.feed_id in ('brand__tab') then 'BrandFeed'
                when dic.feed_id in ('express__tab') then 'ExpressFeed'
                when dic.feed_id like '%tag%' then 'Temp_tag'
                when dic.feed_id like '%xparam%' then 'Temp_xparam'
                when dic.feed_id like '%reach-cids%' then 'Temp_reach-cids'
                else 'Unknown'
            end,
            ''
        )
    ) as search_metrics_id,

    dic.dt as dt,
    dic.country_code as country_code,
    case when dic.client is null then 'Other' else dic.client end as client,
    case
        when dic.request_time - from_base(substr(dic.uid, 1, 8), 16)
            <= 86400 * 7
        then 'New'
        else 'Existing'
    end as user_type,
    case
        when dic.gender = '1' then 'Male'
        when dic.gender = '2' then 'Female'
        else 'Unknown'
    end as gender,
    dic.source as source,
    case
        when dic.tid in (1713, 266) or dic.category_id = 'latest'
        then 'LatestFeed'
        when dic.tid in (213, 1583) then 'RelatedFeed'
        when dic.tid in (234, 235, 353) then 'SearchFeed'
        when dic.feed_id in ('brand__tab') then 'BrandFeed'
        when dic.feed_id in ('express__tab') then 'ExpressFeed'
        when dic.feed_id like '%tag%' then 'Temp_tag'
        when dic.feed_id like '%xparam%' then 'Temp_xparam'
        when dic.feed_id like '%reach-cids%' then 'Temp_reach-cids'
        else 'Unknown'
    end as feed_type,

    count(*) as impression,
    sum(dic.clicks) as click,
    sum(dic.add_to_carts) as atc,
    sum(dic.orders) as txn,
    sum(dic.transaction_gmv) as gmv,
    sum(
        case
            when cast(dic.pos as bigint) <= 25 then dic.transaction_gmv
            else 0
        end
    ) as gmv_pos_25,
    sum(
        case
            when cast(dic.pos as bigint) <= 50 then dic.transaction_gmv
            else 0
        end
    ) as gmv_pos_50,
    sum(
        case
            when cast(dic.pos as bigint) <= 100 then dic.transaction_gmv
            else 0
        end
    ) as gmv_pos_100,
    cast(0 as double) as total_displayed_price,
    sum(dic.pb_click_revenue) as total_pb_revenue,
    sum(
        case
            when dic.clicks > 0 then cast(dic.pos as bigint)
            else 0
        end
    ) as total_click_position,
    sum(
        case
            when dic.add_to_carts > 0 then cast(dic.pos as bigint)
            else 0
        end
    ) as total_atc_position,
    sum(
        case
            when dic.orders > 0 then cast(dic.pos as bigint)
            else 0
        end
    ) as total_txn_position

from {{ ref('daily_impression_context') }} as dic
group by 1, 2, 3, 4, 5, 6, 7, 8
