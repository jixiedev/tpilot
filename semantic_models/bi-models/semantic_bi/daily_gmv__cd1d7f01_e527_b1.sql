{{ config(materialized='view') }}

{#
  Tableau logical view: Relevancy / Latest Feed Growth Tracking / gmv_agg.

  Catalog view.sql:
    1) base — user × day × new_user × country_code × client × latest_feed
       from fct_transaction_variations LEFT JOIN
       txn_direct_attribution_client on (user_id=uid, product_id=cid,
       transaction_id=txn_id); sum GMV/qty, count distinct txn/order
    2) Final — aggregate at dt × new_user × client × country_code with
       latest-feed vs overall buyer/order/txn/qty/GMV measures

  Population filter baked: is_ltd_product != 'true'.

  Extract / lookback window from view.sql left as query-time:
    trxn.dt >= '2022-01-01'
    attr.dt >= '2022-01-01' (subquery filter on attribution)

  Source catalog:
  semantic_layer/prompts/src/tableau/relevancy/latest_feed_growth_tracking/daily_gmv__cd1d7f01_e527_b1.json
#}

with base as (
    select
        trxn.dt,
        trxn.user_id,
        case
            when from_base(substr(trxn.user_id, 1, 8), 16)
                >= to_unixtime(cast(trxn.dt as timestamp))
            then 1
            else 0
        end as new_user,
        case
            when trxn.shipping_country in (
                'US', 'GB', 'DE', 'BR', 'CA', 'AU', 'JP', 'ES'
            )
            then trxn.shipping_country
            else 'Other'
        end as country_code,
        case
            when attr.client = 'androidapp' then 'Android'
            when attr.client = 'iosapp' or attr.client = 'ipadapp' then 'iOS'
            when attr.client = 'web' then 'Web'
            when attr.client = 'mobileweb' then 'Mobile-Web'
            else 'Other'
        end as client,
        case
            when attr.tid in ('266', '1713')
                and (
                    coalesce(attr.feed_id, attr.category_id) like '%latest%'
                    or attr.feed_id = ''
                )
            then 1
            else 0
        end as latest_feed,
        sum(trxn.gmv_variation) as gmv,
        sum(trxn.quantity) as quantity,
        count(distinct trxn.transaction_id) as num_trxn,
        count(distinct trxn.order_id) as num_order
    from {{ ref('fct_transaction_variations') }} as trxn
    left join {{ ref('txn_direct_attribution_client') }} as attr
        on trxn.user_id = attr.uid
        and trxn.product_id = attr.cid
        and trxn.transaction_id = attr.txn_id
    where trxn.is_ltd_product != 'true'
    group by 1, 2, 3, 4, 5, 6
),

gmv_agg as (
    select
        dt,
        new_user,
        client,
        country_code,
        count(
            distinct case when latest_feed = 1 then user_id else null end
        ) as latest_feed_buyers,
        count(distinct user_id) as total_buyers,
        sum(
            case when latest_feed = 1 then num_order else 0 end
        ) as latest_feed_orders,
        sum(
            case when latest_feed = 1 then num_trxn else 0 end
        ) as latest_feed_trxn,
        sum(
            case when latest_feed = 1 then quantity else 0 end
        ) as latest_feed_quantity,
        sum(
            case when latest_feed = 1 then gmv else 0 end
        ) as latest_feed_gmv,
        sum(gmv) as total_gmv,
        sum(num_order) as num_order,
        sum(num_trxn) as num_trxn,
        sum(quantity) as quantity
    from base
    group by 1, 2, 3, 4
)

select
    dt,
    cast(date_trunc('week', dt) as date) as week_start,
    cast(date_trunc('month', dt) as date) as month_start,
    cast(date_trunc('quarter', dt) as date) as quarter_start,
    new_user,
    client,
    country_code,
    latest_feed_buyers,
    total_buyers,
    latest_feed_orders,
    latest_feed_trxn,
    latest_feed_quantity,
    latest_feed_gmv,
    total_gmv,
    num_order,
    num_trxn,
    quantity
from gmv_agg
