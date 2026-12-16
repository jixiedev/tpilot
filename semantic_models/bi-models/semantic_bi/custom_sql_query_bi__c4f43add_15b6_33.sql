{{ config(materialized='view') }}

{#
  Tableau logical view: Product Data / Daily Revenue Summary Tahoe (1) /
  Custom SQL Query.

  Grain: one row per activity_day × country after FULL OUTER JOIN of
  (1) order-approved daily revenue rollup from analytics.daily_rev_tahoe
      (with hedge-rate / tracking joins) and
  (2)+(3) refund GMV rollups from wish.fact_trans_detail attributed by
      refunded_time vs order_approved_time (order_state = 5).

  WMS left join is preserved for parity even though no WMS columns are
  selected — matching tracking rows can fan out line rows before the
  country×day aggregate (same as catalog view.sql).

  Hive remaps:
    wish.fact_trans_detail.c_transaction_id → transaction_id in hedge CTE
    wishwms tracking_number (already extracted from logistics JSON) replaces
      json_extract(logistics, '$.tracking_number')

  Extract / freshness windows from view.sql are left as query-time filters
  (see config.meta.query_time_filters). order_state = 5 is kept — it defines
  the refund population, not a lookback window.

  Source catalog:
  semantic_layer/prompts/src/tableau/product_data/daily_revenue_summary_tahoe_1/custom_sql_query_bi__c4f43add_15b6_33.json
#}

with main as (
    select distinct
        transaction_id,
        order_id,
        variation_id,
        order_approved_time,
        country_code,
        price_before_promotions,
        shipping_before_promotions,
        tax_amount,
        flat_rate_shipping,
        giftcard_amount,
        discount_amount,
        net_amount,
        localized_merchant_eat_cost_amount,
        paid_merchant_usd,
        merchant_eat_cost_amount_usd,
        tax_cost,
        tbd_remit_amount,
        merchant_tax_paid_usd,
        merchant_tax_merch_eat_usd,
        localized_merchant_tax_merch_eat,
        original_full_cost_no_rebate_usd,
        merchant_cost,
        merchant_shipping_cost,
        merchant_price,
        merchant_shipping,
        quantity,
        localized_paid_merchant
    from {{ ref('daily_rev_tahoe') }}
),

fact_hedge as (
    select
        c_transaction_id as transaction_id,
        variation_id,
        merchant_currency_hedged_exchange_rate,
        tracking_id
    from {{ ref('fact_trans_detail') }}
),

base as (
    select
        cast(
            date_format(
                from_unixtime(a.order_approved_time, 'America/Los_Angeles'),
                '%Y-%m-%d'
            ) as date
        ) as order_approved_day,
        a.country_code,
        count(distinct a.transaction_id) as num_transactions,
        count(distinct a.order_id) as num_orders,
        sum(
            coalesce(a.price_before_promotions, 0)
            + coalesce(a.shipping_before_promotions, 0)
            + coalesce(a.tax_amount, 0)
            + coalesce(a.flat_rate_shipping, 0)
        ) as gross_gmv,
        sum(a.giftcard_amount) as giftcard,
        sum(a.discount_amount) as discounts,
        sum(a.net_amount) as net_gmv,
        sum(a.localized_merchant_eat_cost_amount) as localized_merchant_eat_cost_amount,
        sum(a.paid_merchant_usd) as paid_merchant_usd,
        sum(a.merchant_eat_cost_amount_usd) as merchant_eat_cost_in_usd,
        sum(
            coalesce(a.tax_cost, 0) + coalesce(a.tbd_remit_amount, 0)
        ) as tax_cost,
        sum(a.merchant_tax_paid_usd) as merchant_tax_paid_usd,
        sum(a.merchant_tax_merch_eat_usd) as merchant_tax_merch_eat_usd,
        sum(a.localized_merchant_tax_merch_eat) as merchant_tax_merch_eat,
        sum(a.original_full_cost_no_rebate_usd) as orig_full_cost_no_rebate,
        sum(
            coalesce(a.merchant_cost, 0) + coalesce(a.merchant_shipping_cost, 0)
        ) as full_cost_no_rebate,
        sum(a.price_before_promotions) as price_gmv,
        sum(a.shipping_before_promotions) as shipping_gmv,
        sum(
            coalesce(a.tax_amount, 0) + coalesce(a.flat_rate_shipping, 0)
        ) as tax_flat_rate_shipping_gmv,
        sum(a.merchant_price * a.quantity) as merchant_price,
        sum(a.merchant_shipping * a.quantity) as merchant_shipping
    from main as a
    left join fact_hedge as c
        on a.transaction_id = c.transaction_id
        and a.variation_id = c.variation_id
    left join {{ ref('wms_outbound_order_dump_cn_mongo') }} as e
        on c.tracking_id = regexp_extract(e.tracking_number, '[A-Z]+\d+[A-Z]+')
    group by 1, 2
),

refunded_time as (
    select
        cast(
            date_trunc(
                'day',
                date(from_unixtime(refunded_time, 'America/Los_Angeles'))
            ) as date
        ) as refund_day,
        shipping_country,
        sum(refund_amount) as refund_gmv_refunded_time
    from {{ ref('fact_trans_detail') }}
    where order_state = 5
    group by 1, 2
),

order_approved_time as (
    select
        cast(
            date_trunc(
                'day',
                date(from_unixtime(order_approved_time, 'America/Los_Angeles'))
            ) as date
        ) as order_day,
        shipping_country,
        sum(refund_amount) as refund_gmv_order_approved_time
    from {{ ref('fact_trans_detail') }}
    where order_state = 5
    group by 1, 2
)

select
    concat(
        cast(
            coalesce(a.order_approved_day, b.refund_day, c.order_day) as varchar
        ),
        '|',
        coalesce(a.country_code, b.shipping_country, c.shipping_country, '')
    ) as activity_country_id,
    coalesce(a.order_approved_day, b.refund_day, c.order_day) as activity_day,
    coalesce(a.country_code, b.shipping_country, c.shipping_country) as country,
    a.num_transactions,
    a.num_orders,
    a.gross_gmv,
    a.giftcard,
    a.discounts,
    a.net_gmv,
    a.localized_merchant_eat_cost_amount,
    a.paid_merchant_usd,
    a.merchant_eat_cost_in_usd,
    a.tax_cost,
    a.merchant_tax_paid_usd,
    a.merchant_tax_merch_eat_usd,
    a.merchant_tax_merch_eat,
    a.orig_full_cost_no_rebate,
    a.full_cost_no_rebate,
    a.price_gmv,
    a.shipping_gmv,
    a.tax_flat_rate_shipping_gmv,
    a.merchant_price,
    a.merchant_shipping,
    b.refund_gmv_refunded_time,
    c.refund_gmv_order_approved_time
from base as a
full outer join refunded_time as b
    on a.order_approved_day = b.refund_day
    and a.country_code = b.shipping_country
full outer join order_approved_time as c
    on a.order_approved_day = c.order_day
    and a.country_code = c.shipping_country
