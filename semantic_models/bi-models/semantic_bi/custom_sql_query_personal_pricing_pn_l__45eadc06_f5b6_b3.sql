{{ config(materialized='view') }}

{#
  Tableau logical view: Data Science and Engineering / Incentives /
  Custom SQL Query (custom_sql_query_personal_pricing_pn_l__45eadc06_f5b6_b3).

  Implements catalog view.sql over:
    - sweeper.commerce_transaction_personal_price_info
    - core_data.fct_transaction_variations
    - core_data.fct_refund

  Catalog view.sql aggregates to (source_type, dt). This model keeps the
  finer (transaction_id, dt, source_type) grain from the t_txn CTE so
  MetricFlow can reproduce COUNT(DISTINCT transaction_id) and SUMs via
  group-by on source_type / metric_time.

  Extract windows from view.sql are left as query-time filters:
    dt >= '2022-05-01' and dt < 'current_date'
  (catalog literal; applied on personal_price and fct_refund only).

  Refunds are collapsed to transaction_id (sum across refund partition
  days) before the LEFT JOIN so multiple refund dts do not fan out
  t_txn rows. Catalog SQL grouped refunds by (transaction_id, dt) then
  joined on transaction_id only.

  Source catalog:
  semantic_layer/prompts/src/tableau/data_science_and_engineering/incentives/custom_sql_query_personal_pricing_pn_l__45eadc06_f5b6_b3.json
#}

with t_discount as (
    select
        pp.transaction_id,
        pp.discount_id,
        pp.variation_id,
        pp.load_dt as personal_price_dt,
        case
            when pp.source_type like '%1%' then 'RECOMMEND_TO_THREE'
            when pp.source_type like '%2%' then 'SIGNUP_NOTIFICATION'
            when pp.source_type like '%3%' then 'ADD_TO_CART_OFFER'
            when pp.source_type like '%4%' then 'HOURLY_DEAL'
            when pp.source_type like '%5%' then 'BULK_ORDER_OFFER'
            when pp.source_type like '%6%' then 'UPSELL_OFFER'
            when pp.source_type like '%7%' then 'FREE_GIFT_SIGNUP'
            when pp.source_type like '%8%' then 'SIGNUP_GIFT_SHIPPING'
            when pp.source_type like '%9%' then 'DEAL_DASH'
            when pp.source_type like '%10%' then 'ITEM_DISCOUNT_PROMO_CODE'
            when pp.source_type like '%11%' then 'FREE_SAMPLE'
            when pp.source_type like '%12%' then 'FREE_SAMPLE_SHIPPING'
            when pp.source_type like '%13%' then 'DAILY_GIVEAWAY' --Deprecated
            when pp.source_type like '%14%' then 'DAILY_GIVEAWAY_SHIPPING' --Deprecated
            when pp.source_type like '%15%' then 'NEW_USER_GIFT_PACK_WISHLIST' --Deprecated
            when pp.source_type like '%16%' then 'BUNDLE_OFFER' --Deprecated
            when pp.source_type like '%17%' then 'AUCTION' --Deprecated
            when pp.source_type like '%18%' then 'AUCTION_SHIPPING' --Deprecated
            when pp.source_type like '%19%' then 'PRICE_CHOPPER' --Deprecated
            when pp.source_type like '%20%' then 'GROUP_BUY_WITH_FRIENDS' --Deprecated
            when pp.source_type like '%21%' then 'FREE_GIFT_25' --Deprecated
            when pp.source_type like '%22%' then 'FREE_GIFT_25_SHIPPING' --Deprecated
            when pp.source_type like '%23%' then 'MYSTERY_BOX'
            when pp.source_type like '%24%' then 'MYSTERY_BOX_SHIPPING'
            when pp.source_type like '%25%' then 'LTD_PRODUCTS' --Deprecated
            when pp.source_type like '%26%' then 'SHOPPING_PARTY'
            when pp.source_type like '%27%' then 'PRICE_DROP' --Deprecated
            when pp.source_type like '%28%' then 'EPC_CROSS_SELL_SHIPPING' --Deprecated
            when pp.source_type like '%29%' then 'FREE_GIFT_STORE_UA' --Deprecated
            when pp.source_type like '%30%' then 'FREE_GIFT_STORE_UA_SHIPPING' --Deprecated
            when pp.source_type like '%31%' then 'STORE_UPSELL' --Deprecated
            when pp.source_type like '%32%' then 'MSITE_GOOGLE_ADD_TO_CART_OFFER'
            when pp.source_type like '%33%' then 'FLASH_SALE'
            when pp.source_type like '%34%' then 'PREORDER_DISCOUNT' --Deprecated
            when pp.source_type like '%35%' then 'CART_UPSELL_OFFER' --Deprecated
            when pp.source_type like '%36%' then 'LIVE_PREODER_DEPOSIT'
            when pp.source_type like '%37%' then 'ITEM_YOU_VIEWED'
            when pp.source_type like '%38%' then 'FREE_BRAND_GIFT' --Deprecated
            when pp.source_type like '%39%' then 'FREE_BRAND_GIFT_SHIPPING' --Deprecated
            when pp.source_type like '%40%' then 'PREORDER_FULFILLMENT'
            when pp.source_type like '%41%' then 'BUDDY_BUY' --Deprecated
            when pp.source_type like '%42%' then 'GOOGLE_SHOPPING_CART_ABANDONER'
            when pp.source_type like '%43%' then 'PAY_IT_FORWARD'
        end as source_type,
        max(pp.discounted_price_amount) as discount_amount
    from {{ ref('commerce_transaction_personal_price_info') }} as pp
    group by 1, 2, 3, 4, 5
),

t_txn as (
    select
        txn.transaction_id,
        txn.dt,
        d.source_type,
        sum(txn.quantity) as quantity,
        sum(txn.gmv_variation) as gmv,
        sum(txn.raw_revenue_variation) as raw_revenue,
        sum(d.discount_amount) as discount_amount
    from {{ ref('fct_transaction_variations') }} as txn
    inner join t_discount as d
        on txn.transaction_id = d.transaction_id
        and txn.variation_id = d.variation_id
    group by 1, 2, 3
),

t_refund as (
    select
        r.transaction_id,
        sum(r.refunded_amount) as refund_amount
    from {{ ref('fct_refund') }} as r
    group by 1
)

select
    t_txn.transaction_id,
    t_txn.source_type,
    t_txn.dt,
    t_txn.quantity,
    t_txn.gmv as gmv_after_discount,
    (t_txn.gmv + t_txn.discount_amount) as gross_gmv,
    t_txn.raw_revenue,
    t_txn.discount_amount,
    coalesce(t_refund.refund_amount, 0) as refund_amount,
    (
        t_txn.raw_revenue
        - coalesce(t_refund.refund_amount, 0)
        - (t_txn.gmv * (0.02 + 0.026 + 0.003))
    ) as adjusted_revenue_after_refund_no_ads,
    (
        t_txn.raw_revenue
        - coalesce(t_refund.refund_amount, 0)
        - (t_txn.gmv * (0.02 + 0.026 + 0.003 + 0.165))
    ) as adjusted_revenue_after_refund_ads
from t_txn
left join t_refund
    on t_txn.transaction_id = t_refund.transaction_id
