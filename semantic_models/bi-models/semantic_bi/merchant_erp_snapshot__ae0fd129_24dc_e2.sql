{{ config(materialized='view') }}

{#
  Tableau logical view: WishX Business Development / Daily Stats - BD - V2 /
  Custom SQL Query (merchant ERP snapshot).
  Implements catalog view.sql over Hive refs.

  Grain: one row per merchant × (nullable) order_quarter after LEFT JOINing
  pre-aggregated fact_trans_detail GMV/refunds at merchant_id × order_quarter.
  Merchants with no matching transactions still appear (order_quarter / gmv /
  refunds NULL). Product counts and ERP arrays are merchant-level (repeated
  across order_quarter rows) — use MAX / COUNT DISTINCT, not SUM, for those.

  Baked-in population filters (define who/what is counted in the txn CTE):
    order_state NOT IN (0, 4, 10)
    order_approved_time IS NOT NULL

  Extract / partition window from view.sql left as query-time filter:
    dt >= '2022-04-01'

  Hive refs (schema__table form where that is the wrapper filename):
    wish__dim_all_merchants, dim_all_countries, merchant_authorization,
    fact_trans_detail, dim_all_products.

  Source catalog:
  semantic_layer/prompts/src/tableau/wishx_business_development/daily_stats_bd_v2/merchant_erp_snapshot__ae0fd129_24dc_e2.json
#}

with ma as (
    select
        merchant_id,
        array_agg(partner_name) as erps
    from {{ ref('merchant_authorization') }}
    group by 1
),

t as (
    select
        merchant_id,
        cast(date_trunc('quarter', cast(dt as date)) as date) as order_quarter,
        sum(paid_amount) as gmv,
        sum(refund_amount) as refunds
    from {{ ref('fact_trans_detail') }}
    where order_state not in (0, 4, 10)
      and order_approved_time is not null
      -- query-time extract window (documented; apply at query / SL filter):
      --   dt >= date '2022-04-01'
    group by 1, 2
),

dap as (
    select
        merchant_id,
        count(_id) as all_prods,
        count(case when commerce_active = 1 then _id else null end) as active_prods
    from {{ ref('dim_all_products') }}
    group by 1
)

select distinct
    concat(
        coalesce(dam.merchant_id, ''),
        '|',
        coalesce(cast(t.order_quarter as varchar), '')
    ) as merchant_erp_snapshot_id,

    from_unixtime(dam.reg_time) as reg_time,
    cast(date_trunc('quarter', from_unixtime(dam.reg_time)) as date) as reg_quarter,
    dam.merchant_id,
    dam.merchant_name,
    dam.bd_rep,
    coalesce(dam.suspected_country, dam.merchant_country) as merchant_country,
    case
        when coalesce(dam.suspected_country, dam.merchant_country) = 'CN' then 'CN'
        when coalesce(dam.suspected_country, dam.merchant_country) = 'US' then 'US'
        when coalesce(dam.suspected_country, dam.merchant_country) = 'TR'
            or dac.continent = 'Europe'
            then 'Europe'
        when coalesce(dam.suspected_country, dam.merchant_country) = 'BR' then 'BR'
        else 'ROW'
    end as merchant_region,
    case
        when dam.bd_rep not like '%Support%' then 'Managed'
        else 'GS'
    end as bd_status,
    case
        when dam.merchant_state = 1 then 'Pending'
        when dam.merchant_state = 2 then 'Approved'
        when dam.merchant_state = 3 then 'Disabled'
        when dam.merchant_state = 4 then 'Request Info'
        when dam.merchant_state = 5 then 'Pending Phone'
        when dam.merchant_state = 6 then 'Vacation'
        when dam.merchant_state = 7 then 'Pending Email'
        when dam.merchant_state = 8 then 'Wish Express Only'
        else 'Unclassified'
    end as merchant_state,
    -- array_agg → varchar for MetricFlow categorical + Tableau CONTAINS parity
    array_join(ma.erps, ',') as erps,
    t.order_quarter,
    t.gmv,
    t.refunds,
    dap.all_prods,
    dap.active_prods
from {{ ref('wish__dim_all_merchants') }} as dam
left join {{ ref('dim_all_countries') }} as dac
    on coalesce(dam.suspected_country, dam.merchant_country) = dac.country_code
left join ma
    on dam.merchant_id = ma.merchant_id
left join t
    on dam.merchant_id = t.merchant_id
left join dap
    on dam.merchant_id = dap.merchant_id
