{{ config(materialized='view') }}

{#
  Tableau logical view: Product Data / Refund Dash / Custom SQL Query.

  Catalog view.sql aggregates to order_approved_month × refund_reason_group
  × eat with:
    count(distinct case when order_state = 5 then m_transaction_id end)
    count(distinct m_transaction_id)
    sum(case when order_state = 5 then refund_amount end)
    round(cast(sum(<gmv_variation expr>) as double), 2)

  This model keeps the finer transaction-variation line grain (after the
  same business filters) so MetricFlow can reproduce those measures via
  count_distinct / sum + group-by on month × reason × eat.

  Extract windows from view.sql are left as query-time filters:
    date(from_unixtime(order_approved_time, 'America/Los_Angeles'))
      >= date '2024-01-01'
    date_trunc('month', date(from_unixtime(order_approved_time,
      'America/Los_Angeles')))
      < date_trunc('month', current_date)

  Source catalog:
  semantic_layer/prompts/src/tableau/product_data/refund_dash/custom_sql_query_bi__fabb57cf_bb66_96.json
#}

select
    txn.transaction_variation_id,
    txn.m_transaction_id,
    cast(
        date_trunc(
            'month',
            date(from_unixtime(txn.order_approved_time, 'America/Los_Angeles'))
        ) as date
    ) as order_approved_month,
    case
        when txn.refund_reason_category in (28, 53, 1013, 63, 31, 18)
            then 'Buyer Remorse'
        when txn.refund_reason_category in (50, 57, 48, 37, 55, 51, 58)
            then 'Deprecated'
        when txn.refund_reason_category in (4, 40)
            then 'Buyer Fraud'
        when txn.refund_reason_category in (17, 1006, 1015)
            then 'Merchant Fraud'
        when txn.refund_reason_category in (1, 29, 33, 34)
            then 'Fulfillment/Inventory - Merchant'
        when txn.refund_reason_category in (49, 203)
            then 'Fulfillment/Inventory - Wish Local'
        when txn.refund_reason_category in (39, 41)
            then 'Fulfillment/Inventory - Wish Logistics'
        when txn.refund_reason_category in (
            38, 20, 21, 30, 32, 101, 102, 103, 104, 1010, 35, 1014, 60
        ) then 'INR'
        when txn.refund_reason_category = 36
            then 'Logistics Issue'
        when txn.refund_reason_category in (62, 61, 45, 1011, 47, 200, 208)
            then 'One Off'
        when txn.refund_reason_category in (-1, 59)
            then 'Other'
        when txn.refund_reason_category in (
            24, 42, 1004, 22, 23, 25, 26, 27, 43,
            1001, 1002, 1005, 1007, 1008, 1009, 1012
        ) then 'SNAD'
        when txn.refund_reason_category in (1101, 1102)
            then 'Unknown'
        when txn.refund_reason_category in (201, 202, 204, 206)
            then 'Wish Local INA'
        when txn.refund_reason_category in (44, 46)
            then 'Wish Local Not Picked Up'
        when txn.refund_reason_category in (205, 207)
            then 'Wish Local Ops'
        when txn.refund_reason_category = 65
            then 'Risk'
    end as refund_reason_group,
    case
        when txn.merchant_eat_cost_ratio = 1 then 'Merchant Eat Cost'
        else 'Wish Eat Cost'
    end as eat,
    case
        when txn.order_state = 5 then txn.m_transaction_id
    end as refunded_m_transaction_id,
    case
        when txn.order_state = 5 then txn.refund_amount
    end as refund_gmv,
    cast(
        txn.paid_price
        + txn.paid_shipping
        + coalesce(txn.tax_amount, 0) * case
            when txn.subtotal + txn.total_shipping = 0 then 0
            else (txn.paid_price + txn.paid_shipping)
                / (txn.subtotal + txn.total_shipping)
        end
        + coalesce(txn.flat_rate_shipping, 0) * case
            when txn.subtotal + txn.total_shipping = 0 then 0
            else (txn.paid_price + txn.paid_shipping)
                / (txn.subtotal + txn.total_shipping)
        end
        - coalesce((txn.discount_amount + txn.total_credits_applied), 0) * case
            when txn.subtotal + txn.total_shipping = 0 then 0
            else (txn.paid_price + txn.paid_shipping)
                / (txn.subtotal + txn.total_shipping)
        end
        as double
    ) as gmv_variation
from {{ ref('fact_trans_detail') }} as txn
where
    txn.variation_id not in (
        '000000000000000000000001',
        '000000000000000000000003'
    )
    and coalesce(txn.payment_received_time, txn.order_approved_time) is not null
    and txn.state not in (0, 4, 10)
    and (
        txn.refunded_time
            >= coalesce(txn.payment_received_time, txn.order_approved_time)
        or txn.refunded_time is null
    )
