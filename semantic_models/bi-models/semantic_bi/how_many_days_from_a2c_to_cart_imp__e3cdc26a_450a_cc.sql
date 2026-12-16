{{ config(materialized='view') }}

{#
  Tableau logical view: Merchant Risk / Consumer Funnel / Custom SQL Query
  (days from prior A2C to cart impression, with same-day checkout).

  Grain: one row per (dt, day_gap, rfm_aggregated_segment, rfm_user_segment)
  with pre-aggregated user counts. Implements catalog view.sql over Hive refs:
    sweeper_pt__requests, fct_transaction_variations,
    user_rfm_segment_label_log, fct_dau.

  Business filters kept in the view:
    - is_ltd_product != 'true' (buyer exclusion)
    - _tid IN (89, 30371, 33918) (cart impression request types)
    - num_a2c_actions > 0 (prior A2C cohort for day_gap)

  Tableau extract windows (requests/buyers dt >= '2023-01-01',
  dau_date >= '2022-12-01') are left as query-time filters.

  Catalog:
  semantic_layer/prompts/src/tableau/merchant_risk/consumer_funnel/how_many_days_from_a2c_to_cart_imp__e3cdc26a_450a_cc.json
#}

with buyers as (
    select distinct
        m.dt,
        m.user_id
    from {{ ref('fct_transaction_variations') }} as m
    where m.is_ltd_product != 'true'
),

cart_imp as (
    select distinct
        r.dt,
        r._uid as user_id
    from {{ ref('sweeper_pt__requests') }} as r
    where r._tid in (89, 30371, 33918)
),

a2c_users as (
    select distinct
        a.dau_activity_date as dt,
        a.user_id
    from {{ ref('fct_dau') }} as a
    where a.num_a2c_actions > 0
),

user_day as (
    select
        a.dt,
        a.user_id,
        ll.rfm_aggregated_segment,
        ll.rfm_user_segment,
        case
            when buyers.user_id is null then 'n'
            else 'y'
        end as if_order,
        min(date_diff('day', date(b.dt), date(a.dt))) as day_gap
    from cart_imp as a
    left join buyers
        on a.dt = buyers.dt
        and a.user_id = buyers.user_id
    left join {{ ref('user_rfm_segment_label_log') }} as ll
        on a.dt = ll.dt
        and a.user_id = ll.user_id
    left join a2c_users as b
        on a.user_id = b.user_id
        and b.dt <= a.dt
    group by 1, 2, 3, 4, 5
)

select
    agg.dt,
    agg.day_gap,
    case
        when agg.day_gap = 0 then '=0'
        when agg.day_gap <= 5 then '<=5'
        when agg.day_gap <= 10 then '<=10'
        else '>10'
    end as day_gap_bucket,
    agg.rfm_aggregated_segment,
    agg.rfm_user_segment,
    agg.users,
    agg.order_users
from (
    select
        ud.dt,
        ud.day_gap,
        ud.rfm_aggregated_segment,
        ud.rfm_user_segment,
        count(ud.user_id) as users,
        count(distinct case when ud.if_order = 'y' then ud.user_id end) as order_users
    from user_day as ud
    group by 1, 2, 3, 4
) as agg
