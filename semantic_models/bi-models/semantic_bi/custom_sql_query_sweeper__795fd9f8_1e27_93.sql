{{ config(materialized='view') }}

{#
  Tableau logical view: Ops Analytics / Quick Return Category Adhoc /
  custom_sql_query.

  Grain: one row per fact_trans_detail variation line (c_transaction_id ×
  variation_id) after joins to wishpost (as-of max dt, 250d lookback),
  ppcx_funnel_nholmes (on m_transaction_id), dim_refund_reasons, and
  true_tags_clean. Population: released_to_merchant_time is not null.

  view.sql pre-aggregates with GROUP BY dimensions + COUNT DISTINCT / AVG /
  SUM. This model keeps the finer fact-line grain and exposes MetricFlow
  metrics (count_distinct / average / sum) for query-time rollup.

  Extract windows (dt >= 2022-01-01 and transaction_date between
  2022-01-01 and 2022-09-28) are left as query-time filters.

  Catalog:
  semantic_layer/prompts/src/tableau/ops_analytics/quick_return_category_adhoc/custom_sql_query_sweeper__795fd9f8_1e27_93.json
#}

with wishpost_as_of as (

    select
        c.tracking_id,
        c.tracking_id_post,
        c.delivery_program,
        c.order_channel_post,
        c.order_channel,
        c.registered_post,
        c.registered,
        c.delivered_ts,
        c.last_mile_carrier
    from {{ ref('wishpost_order_clean_full_cycle') }} as c
    where c.time >= to_unixtime(date_add('day', -250, current_date))
      and c.dt in (
            select max(c2.dt)
            from {{ ref('wishpost_order_clean_full_cycle') }} as c2
        )

)

select
    concat(
        coalesce(a.transaction_variation_id, ''),
        '|',
        coalesce(ppcx.ppcx_funnel_line_id, '')
    ) as quick_return_row_id,

    a.refund_reason_category,
    a.shipping_country,
    r.titled_name as md_reason,

    case
        when c.delivery_program is null and a.is_wish_express = 'false'
            then 'Unmanaged - nonwishpost'
        when c.delivery_program is null and a.is_wish_express = 'true'
            then 'Wish_Express'
        when c.delivery_program = 'Dropship'
            then 'Unmanaged - wishpost'
        when c.delivery_program = 'Fusion'
            then 'Local Pick Up'
        when c.delivery_program = 'FBW'
            then 'FBW-CN'
        else c.delivery_program
    end as delivery_program,

    f.category_name,

    cast(from_unixtime(a.released_to_merchant_time) as date)
        as released_to_merchant_date,
    cast(from_unixtime(ppcx.refund_time) as date) as refund_date,

    case
        when a.qty_refunded > 0 then 'Refunded'
        else 'Non_Refunded'
    end as refund_flag,

    coalesce(c.registered_post, c.registered) as is_tracked_flag,

    case
        when r.titled_name = 'Item Returned To Sender'
            or r.titled_name = 'Store Uploaded Inventory Return'
            then 'Return'
        else 'Not Returned'
    end as return_flag,

    a.m_transaction_id,
    a.c_transaction_id,
    a.paid_shipping,
    a.paid_price,
    a.gmv,
    a.refund_amount,
    a.quantity,
    a.qty_refunded,

    case
        when r.titled_name = 'Item Returned To Sender'
            or r.titled_name = 'Store Uploaded Inventory Return'
            then a.refund_amount
        else 0
    end as return_amount,

    case
        when r.titled_name = 'Item Returned To Sender'
            or r.titled_name = 'Store Uploaded Inventory Return'
            then a.qty_refunded
        else 0
    end as return_units,

    a.transaction_date,
    a.dt

from {{ ref('fact_trans_detail') }} as a
left join wishpost_as_of as c
    on a.tracking_id = c.tracking_id
left join {{ ref('ppcx_funnel_nholmes') }} as ppcx
    on a.m_transaction_id = ppcx.m_transaction_id
left join {{ ref('analytics__dim_refund_reasons') }} as r
    on a.refund_reason_category = r.refund_reason_category
left join {{ ref('true_tags_clean') }} as f
    on a.product_id = f.product_id
where a.released_to_merchant_time is not null
