{{ config(materialized='view') }}

{#
  Tableau Custom SQL — Growth DS / DE Postcard Campaign Dashboard /
  Custom SQL Query (overall_performance).

  Catalog view.sql drives from test.DE_postcards_users_0622 (user_id, bucket),
  LEFT JOINs per-user GMV (bi.order_level, dt >= 2023-07-06), activity
  (core_data.fct_dau, dt >= 2023-07-06), and lifetime GMV
  (core_data.fct_transaction_variations INNER JOIN; lifetime_gmv_0528 uses
  dt <= 2023-05-28), then aggregates to bucket with COUNT DISTINCT /
  SUM / AVG measures.

  PARITY GAP: test.DE_postcards_users_0622 has no Hive wrapper, is not in
  catalog physical_tables, and is not in sources.yml — cannot ref(). Cohort
  spine is approximated as distinct order_level.user_id with
  dt >= 2023-07-06 (same workbook pattern as transaction_details); bucket
  is always NULL. Cohort-only users without orders and true experiment
  buckets are missing until that wrapper exists.

  Grain: one row per approximated user (finer than catalog GROUP BY bucket)
  so MetricFlow count_distinct / sum / average + group-by bucket can
  reproduce the Custom SQL rollup once bucket is populated.

  Campaign-start predicates (order_level / fct_dau dt >= 2023-07-06) and
  lifetime_gmv_0528 cutoff (dt <= 2023-05-28) are view-definition windows
  from Custom SQL, baked in. Synthetic campaign_start_dt anchors MetricFlow
  (catalog output has no time column).

  Source catalog:
  semantic_layer/prompts/src/tableau/growth_ds/de_postcard_campaign_dashboard/overall_performance__b3bf4377_4dc8_82.json
#}

with users as (
    select distinct
        b.user_id,
        cast(null as varchar) as bucket
    from {{ ref('order_level') }} as b
    where b.dt >= date '2023-07-06'
),

gmv as (
    select
        a.user_id,
        max(a.bucket) as bucket,
        count(distinct b.transaction_id) as num_txn,
        sum(b.gmv) as gmv
    from users as a
    left join {{ ref('order_level') }} as b
        on a.user_id = b.user_id
        and b.dt >= date '2023-07-06'
    group by 1
),

activity as (
    select
        a.user_id,
        max(a.bucket) as bucket,
        sum(c.num_impressions) as num_impressions,
        sum(c.num_clicks) as num_clicks,
        sum(c.num_a2c_actions) as num_a2c_actions
    from users as a
    left join {{ ref('fct_dau') }} as c
        on a.user_id = c.user_id
        and c.dt >= date '2023-07-06'
    group by 1
),

lifetime_gmv as (
    select
        a.user_id,
        sum(
            case
                when d.dt <= date '2023-05-28' then d.gmv_variation
                else 0
            end
        ) as lifetime_gmv_0528,
        sum(d.gmv_variation) as lifetime_gmv
    from users as a
    inner join {{ ref('fct_transaction_variations') }} as d
        on a.user_id = d.user_id
    group by 1
)

select
    a.user_id,
    a.bucket,
    date '2023-07-06' as campaign_start_dt,

    coalesce(c.num_impressions, 0) as num_impressions,
    coalesce(c.num_clicks, 0) as num_clicks,
    coalesce(c.num_a2c_actions, 0) as num_a2c_actions,
    coalesce(b.num_txn, 0) as num_txn,
    coalesce(b.gmv, 0) as gmv,
    d.lifetime_gmv,
    d.lifetime_gmv_0528,

    case when coalesce(c.num_impressions, 0) >= 1 then 1 else 0 end as has_impressions,
    case when coalesce(c.num_clicks, 0) >= 1 then 1 else 0 end as has_clicks,
    case when coalesce(c.num_a2c_actions, 0) >= 1 then 1 else 0 end as has_a2c,
    case when coalesce(b.num_txn, 0) >= 1 then 1 else 0 end as has_txn,

    case a.bucket
        when 'A5' then 5
        when 'A10' then 10
        when 'B5' then 5
        when 'B10' then 10
        else 0
    end as wish_cash_incentive
from users as a
left join gmv as b
    on a.user_id = b.user_id
left join activity as c
    on a.user_id = c.user_id
left join lifetime_gmv as d
    on a.user_id = d.user_id
