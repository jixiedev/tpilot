{{ config(materialized='view') }}

{#
  Logical Tableau view — Merchant Risk / Merchant Risk / Custom SQL Query
  (wish_eat_cost).
  Catalog view.sql aggregates buyer_risk_okr_raw refunds (paid txns from
  2022-01-01) with dim_refund_reasons to week × reason × WEC type ×
  payment/funding/country/client grain, then sums gross_gmv and wish eat
  cost. Nested MAX/SUM per transaction_id cannot be reproduced via a finer
  grain + simple MetricFlow group-by, so this model matches that extract
  grain.

  Source catalog:
  semantic_layer/prompts/src/tableau/merchant_risk/merchant_risk/wish_eat_cost__1d623788_c06e_7e.json
#}

with line_agg as (
    select
        sum(coalesce(dct.refund_amount, 0)) as wish_eat_cost,
        sum(coalesce(dct.refund_to_og_amount, 0)) as refund_to_og_amount,
        sum(coalesce(dct.refund_to_wc_amount, 0)) as refund_to_wc_amount,
        max(coalesce(dct.total, 0)) as total,
        max(coalesce(dct.cash, 0)) as cash,
        max(dct.refund_reason_category) as refund_reason_category,
        max(
            case
                when dct.is_wish_eat_cost = 'WISH_ADMIN_EATS_COST'
                    then 'Wish Eats Whole Cost'
                when dct.is_wish_eat_cost = 'WISH_ADMIN_BOTH_EAT_COST'
                    then 'Wish Eats Partial Cost'
                else 'Not WEC or New WEC Type'
            end
        ) as wish_eat_cost_type,
        max(
            case
                when dct.refund_reason_category in (4, 17, 40, 54)
                    then 'Fraud-wish eat cost'
                when dct.refund_reason_category in (1004, 1015, 1006, -1, 42, 24)
                    then 'Fraud-merchant eat cost'
                when dct.refund_reason_category in (
                    46, 201, 202, 203, 204, 205, 206, 28, 35, 18, 20, 44, 27,
                    31, 33, 26, 25, 24, 23, 22, 8, 32, 30, 60, 49, 47, 207
                )
                    then 'Wish Local'
                when dct.refund_reason_category in (1, 34, 61, 43, 62)
                    then 'Merchant'
                when dct.refund_reason_category in (50, 45, 39, 21, 29, -1)
                    then 'Misc Wish Related'
                else 'Other'
            end
        ) as refund_reason_category_group,
        cast(from_unixtime(dct.transaction_time) as timestamp) as txn_time,
        cast(from_unixtime(dct.refunded_time) as timestamp) as refund_time,
        dct.transaction_id,
        concat(
            concat(cast(dct.refund_reason_category as varchar), ' '),
            rr.titled_name
        ) as reason,
        rr.cs_reason as cs_reason,
        dct.payment_type,
        dct.shipping_country,
        dct.funding_type,
        dct.card_issuer,
        dct.client
    from {{ ref('buyer_risk_okr_raw') }} as dct
    left join {{ ref('analytics__dim_refund_reasons') }} as rr
        on dct.refund_reason_category = rr.refund_reason_category
    where cast(from_unixtime(dct.transaction_time) as date) >= date '2022-01-01'
      and cast(from_unixtime(dct.refunded_time) as date) >= date '2022-01-01'
      and dct.payment_received_time is not null
    group by
        cast(from_unixtime(dct.transaction_time) as timestamp),
        cast(from_unixtime(dct.refunded_time) as timestamp),
        dct.transaction_id,
        concat(
            concat(cast(dct.refund_reason_category as varchar), ' '),
            rr.titled_name
        ),
        rr.cs_reason,
        dct.payment_type,
        dct.shipping_country,
        dct.funding_type,
        dct.card_issuer,
        dct.client
),

m as (
    select
        txn_time,
        refund_time,
        refund_reason_category,
        wish_eat_cost_type,
        refund_reason_category_group,
        reason,
        cs_reason,
        shipping_country,
        case
            when funding_type = 1 then 'CREDIT'
            when funding_type = 2 then 'DEBIT'
            when funding_type = 3 then 'PREPAID'
            when funding_type = 4 then 'CHARGE'
            when funding_type = 5 then 'DEFFERED_DEBIT'
            when funding_type = 6 then 'PREPAID_RELOADABLE'
            when funding_type = 7 then 'PREPAID_NONRELOADABLE'
            else null
        end as funding_type_translated,
        case
            when payment_type = -1 then 'FREE'
            when payment_type = 0 then 'PAYPAL'
            when payment_type = 1 then 'BRAINTREE'
            when payment_type = 2 then 'BRAINTREE_FB'
            when payment_type = 3 then 'STRIPE'
            when payment_type = 4 then 'BRAINTREE_GOOGLE'
            when payment_type = 5 then 'STRIPE_GOOGLE'
            when payment_type = 6 then 'BOLETO'
            when payment_type = 7 then 'STRIPE_APPLE_PAY'
            when payment_type = 8 then 'KLARNA'
            when payment_type = 9 then 'ADYEN'
            when payment_type = 10 then 'EBANX'
            when payment_type = 11 then 'OXXO'
            when payment_type = 12 then 'UNKNOWN'
            when payment_type = 13 then 'TWITTERDIRECTBUY'
            when payment_type = 14 then 'BOKU'
            when payment_type = 15 then 'AFFIRM'
            when payment_type = 16 then 'BRAINTREE_PAYPAL'
            when payment_type = 17 then 'STRIPE_IDEAL'
            when payment_type = 18 then 'PAYNEARME'
            when payment_type = 19 then 'BRAINTREE_VENMO'
            when payment_type = 20 then 'STRIPE_SAMSUNG_PAY'
            when payment_type = 21 then 'COMMERCE_LOAN'
            when payment_type = 22 then 'PAYTM'
            when payment_type = 23 then 'XENDIT_INVOICE'
            when payment_type = 24 then 'FB_CHECKOUT'
            when payment_type = 25 then 'ADYEN_MOLPAY'
            when payment_type = 26 then 'OFFLINE_CASH'
            when payment_type = 27 then 'BRAINTREE_ACH'
            when payment_type = 28 then 'SHOPIFY_CHECKOUT'
            when payment_type = 29 then 'Dlocal Pix'
            when payment_type = 30 then 'Afterpay'
            when payment_type = 31 then 'Klarna_Paylater'
            when payment_type = 32 then 'Afterpay_CashApp'
            else null
        end as payment_type_translated,
        client,
        sum(total + cash) as gross_gmv,
        sum(wish_eat_cost) as wish_eat_cost,
        sum(refund_to_og_amount) as refund_to_og_amount,
        sum(refund_to_wc_amount) as refund_to_wc_amount
    from line_agg
    group by
        txn_time,
        refund_time,
        refund_reason_category,
        wish_eat_cost_type,
        refund_reason_category_group,
        reason,
        cs_reason,
        shipping_country,
        case
            when funding_type = 1 then 'CREDIT'
            when funding_type = 2 then 'DEBIT'
            when funding_type = 3 then 'PREPAID'
            when funding_type = 4 then 'CHARGE'
            when funding_type = 5 then 'DEFFERED_DEBIT'
            when funding_type = 6 then 'PREPAID_RELOADABLE'
            when funding_type = 7 then 'PREPAID_NONRELOADABLE'
            else null
        end,
        case
            when payment_type = -1 then 'FREE'
            when payment_type = 0 then 'PAYPAL'
            when payment_type = 1 then 'BRAINTREE'
            when payment_type = 2 then 'BRAINTREE_FB'
            when payment_type = 3 then 'STRIPE'
            when payment_type = 4 then 'BRAINTREE_GOOGLE'
            when payment_type = 5 then 'STRIPE_GOOGLE'
            when payment_type = 6 then 'BOLETO'
            when payment_type = 7 then 'STRIPE_APPLE_PAY'
            when payment_type = 8 then 'KLARNA'
            when payment_type = 9 then 'ADYEN'
            when payment_type = 10 then 'EBANX'
            when payment_type = 11 then 'OXXO'
            when payment_type = 12 then 'UNKNOWN'
            when payment_type = 13 then 'TWITTERDIRECTBUY'
            when payment_type = 14 then 'BOKU'
            when payment_type = 15 then 'AFFIRM'
            when payment_type = 16 then 'BRAINTREE_PAYPAL'
            when payment_type = 17 then 'STRIPE_IDEAL'
            when payment_type = 18 then 'PAYNEARME'
            when payment_type = 19 then 'BRAINTREE_VENMO'
            when payment_type = 20 then 'STRIPE_SAMSUNG_PAY'
            when payment_type = 21 then 'COMMERCE_LOAN'
            when payment_type = 22 then 'PAYTM'
            when payment_type = 23 then 'XENDIT_INVOICE'
            when payment_type = 24 then 'FB_CHECKOUT'
            when payment_type = 25 then 'ADYEN_MOLPAY'
            when payment_type = 26 then 'OFFLINE_CASH'
            when payment_type = 27 then 'BRAINTREE_ACH'
            when payment_type = 28 then 'SHOPIFY_CHECKOUT'
            when payment_type = 29 then 'Dlocal Pix'
            when payment_type = 30 then 'Afterpay'
            when payment_type = 31 then 'Klarna_Paylater'
            when payment_type = 32 then 'Afterpay_CashApp'
            else null
        end,
        client
)

select
    concat(
        coalesce(cast(date_trunc('week', date(m.txn_time)) as varchar), ''),
        '|',
        coalesce(m.reason, ''),
        '|',
        coalesce(cast(m.refund_reason_category as varchar), ''),
        '|',
        coalesce(m.refund_reason_category_group, ''),
        '|',
        coalesce(m.cs_reason, ''),
        '|',
        coalesce(m.wish_eat_cost_type, ''),
        '|',
        coalesce(m.funding_type_translated, ''),
        '|',
        coalesce(m.payment_type_translated, ''),
        '|',
        coalesce(
            case
                when m.shipping_country in (
                    'AU', 'CA', 'FR', 'DE', 'GB', 'IT', 'NL', 'NO', 'US',
                    'SE', 'CH', 'BR', 'ES', 'JP', 'MX'
                )
                    then m.shipping_country
                else 'others'
            end,
            ''
        ),
        '|',
        coalesce(cast(m.client as varchar), '')
    ) as wish_eat_cost_row_id,

    cast(date_trunc('week', date(m.txn_time)) as date) as txn_time,

    m.reason as reason,
    m.refund_reason_category as refund_reason_category,
    m.refund_reason_category_group as refund_reason_category_group,
    m.cs_reason as cs_reason,
    m.wish_eat_cost_type as wish_eat_cost_type,
    m.funding_type_translated as funding_type_translated,
    m.payment_type_translated as payment_type_translated,

    case
        when m.shipping_country in (
            'AU', 'CA', 'FR', 'DE', 'GB', 'IT', 'NL', 'NO', 'US',
            'SE', 'CH', 'BR', 'ES', 'JP', 'MX'
        )
            then m.shipping_country
        else 'others'
    end as shipping_country,

    m.client as client,

    case
        when m.client = 1 then 'IOS_APP'
        when m.client = 2 then 'IPAD_APP'
        when m.client = 3 then 'ANDROID_APP'
        when m.client = 4 then 'MOBILE_WEB'
        when m.client = 5 then 'WINDOWS_APP'
        when m.client = 6 then 'WINDOWS_PHONE_APP'
        when m.client = 7 then 'ANDROID_INSTANT_APP'
        else 'others'
    end as client_type,

    'Dummy' as dummy_highlight,

    cast(
        date_add('week', 6, date_trunc('week', date(m.txn_time))) as date
    ) as txn_plus_6week,

    case
        when m.reason in (
            '4 Suspected Fraud',
            '17 Fraudulent Activity',
            '40 Consumer Fraud',
            '54 Merchant Reported Buyer Fraud'
        )
        and m.wish_eat_cost_type = 'Wish Eats Whole Cost'
            then 'y'
        else 'n'
    end as if_fraud,

    sum(m.gross_gmv) as gross_gmv,
    sum(m.refund_to_og_amount) as refund_to_og_amount,
    sum(m.refund_to_wc_amount) as refund_to_wc_amount,
    sum(m.wish_eat_cost) as wish_eat_cost

from m
group by
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15
