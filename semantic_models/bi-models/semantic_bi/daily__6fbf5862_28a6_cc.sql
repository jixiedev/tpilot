{{ config(materialized='view') }}

{#
  Tableau logical view: Growth DS / WBR Dashboard - Growth / Custom SQL Query.
  Implements catalog view.sql over Hive refs at dt × country_code × client
  grain (DAU left-joined to commerce, then region dim).

  MetricFlow cannot reproduce the distinct DAU/click/A2C counts or the
  guest-checkout GMV split after joining commerce_transactions, so this
  model matches the Custom SQL pre-aggregation.

  Extract / workbook windows from view.sql are left as query-time filters
  (not baked in):
    fct_dau_w_bots.dt > '2023-07-17'
    fct_transaction_variations.dt > '2023-07-17'
    commerce_transactions.dt >= '2025-01-01'  (guest CTE only)

  dim_region_country is collapsed (country_code → latest name/region/subregion)
  so the multi-snapshot Hive wrapper does not fan out.
  guest is collapsed to one row per transaction_id (max is_guest_checkout)
  so header+item rows in commerce_transactions do not inflate guest_gmv.

  Derived calendar helpers for YoY day-align charts:
    day_year = make-date(2022, month(dt), day(dt))  [Tableau MAKEDATE]
    day_of_year = day_of_year(dt)                   [Tableau DATEPART]

  Source catalog:
  semantic_layer/prompts/src/tableau/growth_ds/wbr_dashboard_growth/daily__6fbf5862_28a6_cc.json
#}

with guest as (
    select
        transaction_id,
        max(is_guest_checkout) as is_guest_checkout
    from {{ ref('commerce_transactions') }}
    group by 1
),

dau as (
    select
        cast(dt as date) as dt,
        country_code,
        case
            when client = 'androidapp' then 'Android'
            when client in ('iosapp', 'ipadapp') then 'iOS'
            when client = 'web' then 'Web'
            when client = 'mobileweb' then 'Mobile-Web'
            else 'Other'
        end as client,
        count(distinct case when user_type = 'Registered' then user_id end) as num_dau,
        count(
            distinct case
                when user_type = 'Registered' and num_clicks > 0 then user_id
            end
        ) as num_click,
        count(
            distinct case
                when user_type = 'Registered' and num_a2c_actions > 0 then user_id
            end
        ) as num_a2c,
        count(
            distinct case
                when user_type in ('Guest', 'unknown', 'Unclassified') then user_id
            end
        ) as num_dau_guest,
        count(
            distinct case
                when user_type in ('Guest', 'unknown', 'Unclassified')
                    and num_clicks > 0 then user_id
            end
        ) as num_click_guest,
        count(
            distinct case
                when user_type in ('Guest', 'unknown', 'Unclassified')
                    and num_a2c_actions > 0 then user_id
            end
        ) as num_a2c_guest
    from {{ ref('fct_dau_w_bots') }}
    group by 1, 2, 3
),

commerce as (
    select
        cast(t.dt as date) as dt,
        t.shipping_country as country_code,
        case
            when t.client = 0 then 'Web'
            when t.client in (1, 2) then 'iOS'
            when t.client = 3 then 'Android'
            when t.client = 4 then 'Mobile-Web'
            else 'Other'
        end as client,
        sum(t.gmv_variation) as gmv,
        sum(t.raw_revenue_variation) as revenue,
        count(distinct t.user_id) as num_buyers,
        count(distinct t.transaction_id) as num_txn,
        count(distinct t.order_id) as num_orders,
        sum(t.quantity) as quantity,
        sum(
            case
                when s.is_guest_checkout = 'true' then t.gmv_variation
                else 0
            end
        ) as guest_gmv
    from {{ ref('fct_transaction_variations') }} as t
    left join guest as s
        on t.transaction_id = s.transaction_id
    where t.is_ltd_product != 'true'
    group by 1, 2, 3
),

agg as (
    select
        a.dt,
        a.country_code,
        a.client,
        a.num_dau,
        a.num_click,
        a.num_a2c,
        a.num_dau_guest,
        a.num_click_guest,
        a.num_a2c_guest,
        b.gmv,
        b.revenue,
        b.num_buyers,
        b.num_txn,
        b.num_orders,
        b.quantity,
        b.guest_gmv
    from dau as a
    left join commerce as b
        on a.dt = b.dt
        and a.client = b.client
        and a.country_code = b.country_code
),

region_country as (
    select
        country_code,
        max_by(country_name, dt) as country_name,
        max_by(region, dt) as region,
        max_by(subregion, dt) as subregion
    from {{ ref('core_data__dim_region_country') }}
    group by 1
)

select
    a.dt,
    cast(
        format(
            '%04d-%02d-%02d',
            2022,
            month(a.dt),
            day(a.dt)
        ) as date
    ) as day_year,
    day_of_year(a.dt) as day_of_year,
    a.country_code,
    coalesce(b.country_name, 'NA') as country_name,
    coalesce(b.region, 'NA') as region,
    coalesce(b.subregion, 'NA') as subregion,
    a.client,
    a.num_dau as dau,
    a.num_click as num_click,
    a.num_a2c as num_a2c,
    a.num_dau_guest as dau_guest,
    a.num_click_guest as num_click_guest,
    a.num_a2c_guest as num_a2c_guest,
    a.gmv as gmv,
    a.revenue,
    a.guest_gmv,
    a.gmv - a.guest_gmv as reg_gmv,
    a.num_buyers as buyer,
    a.num_txn as txns,
    a.num_orders as orders,
    a.quantity
from agg as a
left join region_country as b
    on a.country_code = b.country_code
