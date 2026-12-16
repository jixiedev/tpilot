{{ config(materialized='view') }}

{#
  Tableau logical view: Merchant Risk / Consumer Funnel / Custom SQL Query
  (same-day A2C → cart impression → order funnel).

  Grain: one row per (dt, client, lifecycle) with pre-aggregated distinct
  user counts. Implements catalog view.sql over Hive refs:
    fct_dau, ulc_active_user_stages_daily, sweeper_pt__requests,
    fct_transaction_variations.

  Business filters kept in the view:
    - num_a2c_actions > 0 (A2C cohort definition)
    - is_ltd_product != 'true' (buyer exclusion)
    - _tid IN (89, 30371, 33918) (cart impression request types)

  Tableau extract window dt / dau_date / requests.dt >= '2022-10-16' is
  left as a query-time filter.

  Catalog:
  semantic_layer/prompts/src/tableau/merchant_risk/consumer_funnel/same_day_a2c_to_orders__54c4c471_ad46_7b.json
#}

with buyers as (
    select distinct
        m.dt,
        m.user_id
    from {{ ref('fct_transaction_variations') }} as m
    where m.is_ltd_product != 'true'
),

a2c_users as (
    select distinct
        a.dau_activity_date as dt,
        a.client,
        j.lifecycle,
        a.user_id
    from {{ ref('fct_dau') }} as a
    left join {{ ref('ulc_active_user_stages_daily') }} as j
        on j.user_id = a.user_id
        and j.dt = a.dau_activity_date
    where a.num_a2c_actions > 0
),

cart_imp as (
    select
        r.dt,
        r._uid as user_id,
        r._client
    from {{ ref('sweeper_pt__requests') }} as r
    where r._tid in (89, 30371, 33918)
)

select
    a.dt,
    a.client,
    a.lifecycle,
    count(distinct a.user_id) as a2c_uid_cnt,
    count(distinct b.user_id) as cart_imp_uid_cnt,
    count(distinct c.user_id) as buyers_uid_cnt
from a2c_users as a
left join cart_imp as b
    on a.dt = b.dt
    and a.user_id = b.user_id
    and a.client = b._client
left join buyers as c
    on a.dt = c.dt
    and c.user_id = a.user_id
group by 1, 2, 3
