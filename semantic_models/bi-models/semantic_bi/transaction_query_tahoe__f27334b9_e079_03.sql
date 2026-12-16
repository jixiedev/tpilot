{{ config(materialized='view') }}

{#
  Tableau logical view: WishX Business Development / Daily Stats - BD - V2 /
  Custom SQL Query.
  Implements catalog view.sql over Hive refs.

  Grain: one row per non-CN merchant × (optional) order_date ×
  shipping_country × refund_reason from the merch LEFT JOIN of pre-
  aggregated fact_trans_detail stats. Merchants with no matching
  transactions still appear (stat columns NULL).

  Pre-aggregation is required: COUNT DISTINCT buyers/products and the
  LTD / Wish Express CASE sums are computed inside the Custom SQL at
  that grain; MetricFlow cannot reproduce the merch-first LEFT JOIN
  plus those distincts from line grain alone without changing
  sum-of-uniques workbook behavior.

  order_date follows view.sql: date_trunc('day', cast(t.dt as date)).

  Extract / inception windows from view.sql left as query-time filters
  (not baked in):
    order_time >= 1609470000
    dt >= date '2022-04-01'

  Baked-in population filters (define who/what is counted):
    COALESCE(suspected_country, merchant_country) != 'CN'
    order_state not in (0, 4, 10)
    order_approved_time is not null

  Hive refs (schema__table form where that is the wrapper filename):
    wish__dim_all_merchants, dim_all_countries, merchant_authorization,
    merchant_quality_score, fact_trans_detail,
    analytics__dim_refund_reasons.

  Source catalog:
  semantic_layer/prompts/src/tableau/wishx_business_development/daily_stats_bd_v2/transaction_query_tahoe__f27334b9_e079_03.json
#}

with merch as (
    select distinct
        dam.merchant_id,
        dam.merchant_name,
        dam.merchant_country,
        from_unixtime(dam.reg_time) as reg_time,
        dam.from_trusted_channel,
        dam.is_deliverr_merchant,
        dam.suspected_country,
        dam.bd_rep,
        dam.signup_source,
        dam.partner_name,
        dac.region,
        dac.sub_region,
        dac.continent,
        mqs.score,
        mqs.wss_tier,
        mqs.card_type,
        ma.erps
    from {{ ref('wish__dim_all_merchants') }} as dam
    left join {{ ref('dim_all_countries') }} as dac
        on coalesce(dam.suspected_country, dam.merchant_country) = dac.country_code
    left join (
        select
            merchant_id,
            array_agg(partner_name) as erps
        from {{ ref('merchant_authorization') }}
        group by 1
    ) as ma
        on dam.merchant_id = ma.merchant_id
    left join {{ ref('merchant_quality_score') }} as mqs
        on dam.merchant_id = mqs.merchant_id
    where coalesce(dam.suspected_country, dam.merchant_country) != 'CN'
),

stat as (
    select
        t.merchant_id,
        t.shipping_country,
        drr.titled_name as refund_reason,
        date_trunc('day', cast(t.dt as date)) as order_date,
        sum(
            case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then t.paid_amount
                else 0
            end
        ) as gmv,
        sum(
            case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then t.quantity
                else 0
            end
        ) as quantity,
        sum(
            case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then t.price * t.quantity
                else 0
            end
        ) as price_x_quantity,
        sum(
            case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.order_state = 5
                    then t.price * t.qty_refunded
                else 0
            end
        ) as refunded_price_x_quantity,
        sum(
            case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then t.shipping * t.quantity
                else 0
            end
        ) as shipping_x_quantity,
        sum(
            case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then t.tax_amount
                else 0
            end
        ) as tax_amount,
        sum(
            case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then t.refund_amount
                else 0
            end
        ) as refunds,
        sum(
            case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.order_state = 5
                    then t.tax_amount
                else 0
            end
        ) as refunded_tax_amount,
        sum(
            case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then 1
                else 0
            end
        ) as orders,
        sum(
            case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.state = 5
                    then 1
                else 0
            end
        ) as refunded_orders,
        sum(
            case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then t.quantity
                else 0
            end
        ) as quantity_sold,
        sum(
            case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.is_wish_express = 'true'
                    then t.paid_amount
                else 0
            end
        ) as we_gmv,
        sum(
            case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.is_wish_express = 'true'
                    then t.tax_amount
                else 0
            end
        ) as we_tax_amount,
        sum(
            case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.is_wish_express = 'true'
                    then t.refund_amount
                else 0
            end
        ) as we_refunds,
        sum(
            case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.is_wish_express = 'true'
                    then 1
                else 0
            end
        ) as we_orders,
        sum(
            case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.is_wish_express = 'true'
                    and t.state = 5
                    then 1
                else 0
            end
        ) as we_refunded_orders,
        sum(
            case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.is_wish_express = 'true'
                    then t.quantity
                else 0
            end
        ) as we_quantity_sold,
        count(
            distinct case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.is_wish_express = 'true'
                    then t.product_id
            end
        ) as we_unique_prods_sold,
        count(
            distinct case
                when (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    and t.is_wish_express = 'true'
                    then t.user_id
            end
        ) as we_unique_buyers,
        count(
            distinct case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then t.product_id
            end
        ) as unique_prods_sold,
        count(
            distinct case
                when t.is_ltd_product = 'false' or t.is_ltd_product is null
                    then t.user_id
            end
        ) as unique_buyers,
        sum(
            case
                when t.refund_reason_category not in (4, 17, 28)
                    and (t.is_ltd_product = 'false' or t.is_ltd_product is null)
                    then t.refund_amount
                else 0
            end
        ) as refunds_excluding_fraud_uc,
        sum(
            case
                when t.is_ltd_product = 'true' and t.order_state = 3
                    then t.paid_amount
                else 0
            end
        ) as lqd_gmv_user_side,
        sum(
            case
                when t.is_ltd_product = 'true' and t.order_state = 3
                    then t.tax_amount
                else 0
            end
        ) as lqd_tax_user_side,
        sum(
            case
                when t.is_ltd_product = 'true' and t.order_state = 3
                    then 1
                else 0
            end
        ) as lqd_orders_user_side,
        sum(
            case
                when t.is_ltd_product = 'true' then 1
                else 0
            end
        ) as lqd_orders_all,
        sum(
            case
                when t.is_ltd_product = 'true' and t.order_state = 3
                    then t.cost + t.shipping_cost
                else 0
            end
        ) as lqd_gmv_paid_to_merchant
    from merch
    left join {{ ref('fact_trans_detail') }} as t
        on merch.merchant_id = t.merchant_id
    left join {{ ref('analytics__dim_refund_reasons') }} as drr
        on t.refund_reason_category = drr.refund_reason_category
    where t.order_state not in (0, 4, 10)
        and t.order_approved_time is not null
        -- query-time extract windows (documented; apply at query / SL filter):
        --   t.order_time >= 1609470000
        --   t.dt >= date '2022-04-01'
    group by 1, 2, 3, 4
)

select
    concat(
        coalesce(merch.merchant_id, ''),
        '|',
        coalesce(stat.shipping_country, ''),
        '|',
        coalesce(stat.refund_reason, ''),
        '|',
        coalesce(cast(stat.order_date as varchar), '')
    ) as bd_txn_stats_id,

    merch.merchant_id,
    merch.merchant_name,
    merch.merchant_country,
    merch.reg_time,
    merch.from_trusted_channel,
    merch.is_deliverr_merchant,
    merch.suspected_country,
    merch.bd_rep,
    merch.signup_source,
    merch.partner_name,
    merch.region,
    merch.sub_region,
    merch.continent,
    merch.score,
    merch.card_type,
    merch.wss_tier,
    -- array_agg → varchar for MetricFlow categorical + Tableau CONTAINS parity
    array_join(merch.erps, ',') as erps,

    coalesce(merch.suspected_country, merch.merchant_country) as country,
    case
        when merch.signup_source = 'BigC' then true
        when merch.erps is not null
            and contains(lower(array_join(merch.erps, ',')), 'bigc')
            then true
        else false
    end as bigc_flag,

    cast(stat.order_date as date) as order_date,
    stat.refund_reason,
    stat.shipping_country,
    stat.gmv,
    stat.quantity,
    stat.price_x_quantity,
    stat.refunded_price_x_quantity,
    stat.shipping_x_quantity,
    stat.refunded_tax_amount,
    stat.tax_amount,
    stat.we_gmv,
    stat.we_tax_amount,
    stat.refunds,
    stat.we_refunds,
    stat.orders,
    stat.we_orders,
    stat.quantity_sold,
    stat.we_quantity_sold,
    stat.refunded_orders,
    stat.we_refunded_orders,
    stat.unique_prods_sold,
    stat.we_unique_prods_sold,
    stat.unique_buyers,
    stat.we_unique_buyers,
    stat.refunds_excluding_fraud_uc,
    stat.lqd_gmv_user_side,
    stat.lqd_orders_all,
    stat.lqd_orders_user_side,
    stat.lqd_gmv_paid_to_merchant
from merch
left join stat
    on merch.merchant_id = stat.merchant_id
