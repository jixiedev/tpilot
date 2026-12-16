{{ config(materialized='view') }}

{#
  Logical Tableau view — Content / Product Authorization / Custom SQL Query
  (sweeper__087a9850_d783_14).

  Catalog view.sql pre-aggregates Local-to-Local products (excluding region
  LIKE 'Wish Local') LEFT JOINed to master_merchant_transactions for
  product-level GMV / refund (30d / 60d / 90d / 12m / lifetime), then rolls
  to region × subcategory_name with COUNT(*) product rows and SUM of those
  measures.

  Grain matches the extract: one row per (region, subcategory_name).
  Measures are pre-aggregated at that grain; rolling windows use
  current_timestamp (view definition, not a query-time extract filter).

  refresh_date = current_date is a MetricFlow agg_time_dimension proxy only
  (not in catalog view.sql). ORDER BY omitted (meaningless on a view).

  Source catalog:
  semantic_layer/prompts/src/tableau/content/product_authorization/sweeper__087a9850_d783_14.json
#}

with t1 as (

    select
        l2l.region,
        l2l.product_id,
        l2l.subcategory_name,
        sum(
            case
                when mmt.state not in (0, 4, 10)
                    and cast(mmt.transaction_time as bigint)
                    >= to_unixtime(cast(current_timestamp as timestamp))
                        - (30 * 60 * 60 * 24)
                then (mmt.price + mmt.shipping) * mmt.quantity
                else 0
            end
        ) as gmv_30d,
        sum(
            case
                when mmt.state not in (0, 4, 10)
                    and cast(mmt.transaction_time as bigint)
                    >= to_unixtime(cast(current_timestamp as timestamp))
                        - (60 * 60 * 60 * 24)
                then (mmt.price + mmt.shipping) * mmt.quantity
                else 0
            end
        ) as gmv_60d,
        sum(
            case
                when mmt.state not in (0, 4, 10)
                    and cast(mmt.transaction_time as bigint)
                    >= to_unixtime(cast(current_timestamp as timestamp))
                        - (90 * 60 * 60 * 24)
                then (mmt.price + mmt.shipping) * mmt.quantity
                else 0
            end
        ) as gmv_90d,
        sum(
            case
                when mmt.state not in (0, 4, 10)
                    and cast(mmt.transaction_time as bigint)
                    >= to_unixtime(cast(current_timestamp as timestamp))
                        - (365 * 60 * 60 * 24)
                then (mmt.price + mmt.shipping) * mmt.quantity
                else 0
            end
        ) as gmv_12m,
        sum(
            case
                when mmt.state not in (0, 4, 10)
                then (mmt.price + mmt.shipping) * mmt.quantity
                else 0
            end
        ) as gmv_lt,
        sum(
            case
                when mmt.state in (5)
                    and cast(mmt.transaction_time as bigint)
                    >= to_unixtime(cast(current_timestamp as timestamp))
                        - (30 * 60 * 60 * 24)
                then mmt.refund_amount
                else 0
            end
        ) as refund_30d,
        sum(
            case
                when mmt.state in (5)
                    and cast(mmt.transaction_time as bigint)
                    >= to_unixtime(cast(current_timestamp as timestamp))
                        - (60 * 60 * 60 * 24)
                then mmt.refund_amount
                else 0
            end
        ) as refund_60d,
        sum(
            case
                when mmt.state in (5)
                    and cast(mmt.transaction_time as bigint)
                    >= to_unixtime(cast(current_timestamp as timestamp))
                        - (90 * 60 * 60 * 24)
                then mmt.refund_amount
                else 0
            end
        ) as refund_90d,
        sum(
            case
                when mmt.state in (5)
                    and cast(mmt.transaction_time as bigint)
                    >= to_unixtime(cast(current_timestamp as timestamp))
                        - (365 * 60 * 60 * 24)
                then mmt.refund_amount
                else 0
            end
        ) as refund_12m,
        sum(
            case
                when mmt.state in (5)
                then mmt.refund_amount
                else 0
            end
        ) as refund_lt
    from {{ ref('ts_local_to_local_product') }} as l2l
    left join {{ ref('master_merchant_transactions') }} as mmt
        on l2l.product_id = mmt.product_id
    where l2l.region not like 'Wish Local'
    group by 1, 2, 3

),

t2 as (

    select
        t1.region,
        t1.subcategory_name,
        count(*) as total_product_amt,
        sum(t1.gmv_30d) as gmv_30d,
        sum(t1.gmv_60d) as gmv_60d,
        sum(t1.gmv_90d) as gmv_90d,
        sum(t1.gmv_12m) as gmv_12m,
        sum(t1.gmv_lt) as gmv_lt,
        sum(t1.refund_30d) as refund_30d,
        sum(t1.refund_60d) as refund_60d,
        sum(t1.refund_90d) as refund_90d,
        sum(t1.refund_12m) as refund_12m,
        sum(t1.refund_lt) as refund_lt
    from t1
    group by 1, 2

)

select
    cast(current_date as date) as refresh_date,
    t2.region,
    t2.subcategory_name,
    t2.total_product_amt,
    round(t2.gmv_30d, 2) as gmv_30d,
    round(t2.gmv_60d, 2) as gmv_60d,
    round(t2.gmv_90d, 2) as gmv_90d,
    round(t2.gmv_12m, 2) as gmv_12m,
    round(t2.gmv_lt, 2) as gmv_lt,
    round(t2.refund_30d, 2) as refund_30d,
    round(t2.refund_60d, 2) as refund_60d,
    round(t2.refund_90d, 2) as refund_90d,
    round(t2.refund_12m, 2) as refund_12m,
    round(t2.refund_lt, 2) as refund_lt,
    t2.refund_lt / t2.gmv_lt as refund_rate
from t2
