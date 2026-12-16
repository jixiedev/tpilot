{{ config(materialized='view') }}

{#
  Logical Tableau view — Pricing / Flat Rate Shipping % / Custom SQL Query.
  Catalog view.sql aggregates to (transaction_date, order_flat_rate_eligible,
  bucket_size) with SUM(gmv_raw/gmv), AVG(item_subtotal*), and
  COUNT(DISTINCT transaction_id). This model keeps one row per filtered
  commerce transaction after FRS eligibility LEFT JOIN so MetricFlow
  sum / average / count_distinct can reproduce those rollups via group-by.

  Business filters preserved: payment approved, order_state not in (0,4,10),
  shipping_country = US, non-LTD, non-gifting, gmv > 0, quantity > 0;
  FRS side eligible=1 and qualified=1.
  Extract windows transaction_date / frs.dt >= date('2023-01-25') (and the
  commented freshness upper bound) are left as query-time filters.

  Source catalog:
  semantic_layer/prompts/src/tableau/pricing/flat_rate_shipping/frs_bucket_size__a836b10d_ba69_53.json
#}

with gmv_all as (
    select
        t.c_transaction_id as transaction_id,
        cast(
            from_unixtime(t.transaction_time, 'America/Los_Angeles') as date
        ) as transaction_date,
        sum(t.item_price) as item_subtotal,
        sum(t.paid_price) as item_subtotal_net_credits,
        max(t.discount_amount) as discount_at_transaction_level,
        sum(t.gmv) as gmv_raw,
        sum(t.gmv) - max(t.discount_amount) as gmv
    from {{ ref('fact_trans_detail') }} as t
    where t.order_approved_time is not null
      and t.order_state not in (0, 4, 10)
      and t.shipping_country in ('US')
      and (t.is_ltd_product is null or t.is_ltd_product = 'false')
      and t.is_gifting = 'false'
      and t.gmv > 0
      and t.quantity > 0
    group by 1, 2
),

bucket as (
    select
        g.transaction_id,
        g.transaction_date,
        g.item_subtotal,
        g.item_subtotal_net_credits,
        g.discount_at_transaction_level,
        g.gmv_raw,
        g.gmv,
        case
            when g.item_subtotal < 10 then '<10'
            when g.item_subtotal >= 10 and g.item_subtotal < 20 then '[10,20)'
            when g.item_subtotal >= 20 and g.item_subtotal < 30 then '[20,30)'
            when g.item_subtotal >= 30 and g.item_subtotal < 40 then '[30,40)'
            when g.item_subtotal >= 40 then '>=40'
        end as bucket_size
    from gmv_all as g
),

frs_tran_id as (
    select distinct
        f.c_transaction_id as transaction_id,
        'FRS eligible & qualified' as order_flat_rate_eligible
    from {{ ref('free_and_flat_rate_shipping') }} as f
    where f.order_flat_rate_eligible = 1
      and f.order_flat_rate_qualified = 1
)

select
    a.transaction_id,
    a.transaction_date,
    b.order_flat_rate_eligible,
    a.bucket_size,
    a.gmv_raw,
    a.gmv,
    a.item_subtotal,
    a.item_subtotal_net_credits
from bucket as a
left join frs_tran_id as b
    on a.transaction_id = b.transaction_id
