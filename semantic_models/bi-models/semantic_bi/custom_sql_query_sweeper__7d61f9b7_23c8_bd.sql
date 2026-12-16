{{ config(materialized='view') }}

{#
  Logical Tableau view: Customer Support / 2022 CS Finance Contact Ratio /
  Custom SQL Query (sweeper).

  Implements catalog view.sql over Hive refs at locale × month grain.
  Orders (fact_trans_detail × master_users × dim_locale_code_nholmes) and
  tickets (logical_queue × merch_locale_lookup_nholmes) are aggregated
  independently, then INNER JOINed on month + normalized locale — MetricFlow
  cannot reproduce that dual-stream join via a finer single-fact grain, so
  this model matches the Custom SQL extract grain.

  Time keys use America/Los_Angeles:
    orders:  date_trunc('month', date(from_unixtime(transaction_time, ...)))
    tickets: date_trunc('month', date(from_unixtime(time, ...)))

  Baked-in population filters (true view definition):
    - orders: state in (1,3,5); refund_reason_category is null or != 28
    - tickets: assigned_to_queue like 'true'
    - Greek / Norwegian locale_label normalization on the ticket side

  Extract / lookback windows left as query-time filters:
    - fact_trans_detail.dt > date '2021-01-01'
    - date(fact_trans_detail.dt) > date_add('month', -18, current_date)
    - date(logical_queue.dt) > date_add('month', -18, current_date)

  Source catalog:
  semantic_layer/prompts/src/tableau/customer_support/2022_cs_finance_contact_ratio/custom_sql_query_sweeper__7d61f9b7_23c8_bd.json
#}

with orders as (
    select
        cast(
            date_trunc(
                'month',
                date(from_unixtime(ftd.transaction_time, 'America/Los_Angeles'))
            ) as date
        ) as txn_month,
        dlc.locale,
        count(*) as valid_orders
    from {{ ref('fact_trans_detail') }} as ftd
    inner join {{ ref('master_users') }} as mu
        on mu.user_id = ftd.user_id
    inner join {{ ref('dim_locale_code_nholmes') }} as dlc
        on dlc.code = cast(mu.locale as int)
    where ftd.state in (1, 3, 5)
      and (
          ftd.refund_reason_category is null
          or ftd.refund_reason_category != 28
      )
    group by 1, 2
),

tix_agg as (
    select
        lq.locale,
        cast(
            date_trunc(
                'month',
                date(from_unixtime(lq.time, 'America/Los_Angeles'))
            ) as date
        ) as tix_month,
        count(lq.ticket_id) as inbound_volume,
        count(distinct lq.ticket_id) as ticket_volume
    from {{ ref('logical_queue') }} as lq
    where lq.assigned_to_queue like 'true'
    group by 1, 2
),

tix as (
    select
        case
            when mll.locale_label like '%Greek%' then 'Greek'
            when mll.locale_label like '%Norwegian%' then 'Norwegian'
            else mll.locale_label
        end as locale_label,
        ta.tix_month,
        ta.inbound_volume,
        ta.ticket_volume
    from tix_agg as ta
    left join {{ ref('merch_locale_lookup_nholmes') }} as mll
        on ta.locale = mll.locale
)

select
    concat(
        cast(t.locale_label as varchar),
        '|',
        cast(o.txn_month as varchar)
    ) as locale_month_id,

    t.locale_label as locale,
    o.txn_month as rolling_month,
    o.valid_orders,
    coalesce(t.inbound_volume, 0) as inbound_volume,
    coalesce(t.ticket_volume, 0) as ticket_volume,
    round(
        coalesce(t.inbound_volume, 0) * 100.0 / o.valid_orders,
        2
    ) as inbound_contact_ratio,
    round(
        coalesce(t.ticket_volume, 0) * 100.0 / o.valid_orders,
        2
    ) as ticket_contact_ratio
from orders as o
inner join tix as t
    on o.txn_month = t.tix_month
   and o.locale = t.locale_label
