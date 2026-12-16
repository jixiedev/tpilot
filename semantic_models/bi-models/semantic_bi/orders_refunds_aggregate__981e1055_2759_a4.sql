{{ config(materialized='view') }}

{#
  Logical Tableau view: Customer Support / Refunds and Returns 2.0 /
  Custom SQL Query (Orders Refunds Aggregate).

  Implements catalog view.sql over Hive refs at shipped PPCX variation
  grain with LEFT JOINs to merchant dispute (m_transaction_id), ticket
  truth (transaction_id + variation_id), and dim_region_country
  (country_code → country_name). Catalog view.sql pre-aggregates to
  week × dimension keys; MetricFlow reproduces that rollup via group-by.

  Time key is transaction_time (not refund_time):
    date_trunc('week', from_unixtime(transaction_time)) → week_start
  shipped_gmv = SUM(gmv_variation); post_fulfilled_refunded_gmv =
  SUM(ppcx.refund_amount). WHERE shipped = TRUE is baked in.

  dim_region_country collapsed to latest dt per country_code to avoid
  partition fan-out (catalog joins raw dim). Ticket join may fan out
  when multiple tickets share a variation line (same as Custom SQL).

  Column rename (MetricFlow reserved time grain): week → week_start.

  Source catalog:
  semantic_layer/prompts/src/tableau/customer_support/refunds_and_returns_2_0/orders_refunds_aggregate__981e1055_2759_a4.json
#}

with region_map as (
    select
        geo.country_code,
        max_by(geo.country_name, geo.dt) as country_name
    from {{ ref('core_data__dim_region_country') }} as geo
    group by geo.country_code
)

select
    concat(
        ppcx.transaction_id,
        '|',
        ppcx.variation_id,
        '|',
        coalesce(ticket.ticket_id, '')
    ) as orders_refunds_aggregate_id,

    cast(
        date_trunc('week', from_unixtime(ppcx.transaction_time)) as date
    ) as week_start,

    ppcx.wss,
    ppcx.refund_actor,
    ppcx.shipping_country,
    dac.country_name,
    ppcx.issue_request_categorization,
    ppcx.structured_product_ancestor_category,
    ppcx.price_bucket,
    coalesce(ppcx.delivery_program, 'Untracked') as delivery_program,

    case
        when dispute.wish_eat_cost = 1 then 0
        else ppcx.merchant_eat_cost
    end as merchant_eat_cost,

    case
        when (
            case
                when dispute.wish_eat_cost = 1 then 0
                else ppcx.merchant_eat_cost
            end
        ) = 1 then 'Merchant'
        when (
            case
                when dispute.wish_eat_cost = 1 then 0
                else ppcx.merchant_eat_cost
            end
        ) = 0 then 'Wish'
    end as who_funded_the_refunds,

    ppcx.md_refund_reason,

    case
        when dispute.wish_eat_cost = 1 then 'Merchant Dispute Approved'
        when dispute.dispute_id is not null then 'Merchant Dispute Not Approved'
        else 'No Merchant Dispute'
    end as dispute_status,

    case
        when ppcx.shipped = true
            and ticket.parent_issue_type_string = 'Issue with Item'
            then 'SNAD Claim'
        when ppcx.shipped = true
            and ticket.parent_issue_type_string = 'INR'
            then 'INR Claim'
        else null
    end as claim,

    case
        when position(
            'Women' in coalesce(ppcx.structured_product_ancestor_category, '')
        ) > 0 then true
        else false
    end as is_womens_clothing,

    case
        when cast(
            date_trunc('week', from_unixtime(ppcx.transaction_time)) as date
        ) > date_add('day', -200, current_date)
        then true
        else false
    end as valid_delivery_program_week,

    ppcx.m_transaction_id,
    ppcx.transaction_id,
    ppcx.variation_id,
    ticket.ticket_id,
    ticket.parent_issue_type_string,

    ppcx.gmv_variation,
    ppcx.refund_amount,

    dispute.dispute_id,
    dispute.wish_eat_cost as dispute_wish_eat_cost,
    dispute.dispute_gmv_in_usd,

    case
        when dispute.dispute_id is not null then dispute.dispute_gmv_in_usd
        else 0
    end as disputed_refund_gmv,

    case
        when dispute.wish_eat_cost = 1 then dispute.dispute_gmv_in_usd
        else 0
    end as approved_dispute_gmv

from {{ ref('ppcx_funnel') }} as ppcx
left join {{ ref('consumer__merchant_dispute_result') }} as dispute
    on ppcx.m_transaction_id = dispute.m_transaction_id
left join {{ ref('ticket_truth_nholmes') }} as ticket
    on ticket.variation_id = ppcx.variation_id
    and ticket.transaction_id = ppcx.transaction_id
left join region_map as dac
    on dac.country_code = ppcx.shipping_country
where ppcx.shipped = true
