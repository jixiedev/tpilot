{{ config(materialized='view') }}

{#
  Logical Tableau view — Supply Data / Exploration Dashboard / Custom SQL Query
  (exploration_ctr_funnel).

  Implements catalog view.sql over Hive refs:
    search.ctr_exploration_daily_feed_client → xpl_cid_day (dt × cid) then
      xpl_base (dt) with sum / count(distinct) / approx_percentile
    wish.daily_commerce_product_metrics → platform_base (dt) where
      impressions > 0, then LEFT JOIN xpl_base on dt

  Grain matches the extract: one row per dt with exploration funnel
  totals joined to platform-wide product metrics for the same day.

  Business filter preserved:
    - platform_base: impressions > 0

  Extract window left as query-time filter:
    - dt >= '2022-05-01' on both sources (not baked)

  Source catalog:
  semantic_layer/prompts/src/tableau/supply_data/exploration_dashboard/exploration_ctr_funnel__476890fc_417e_aa.json
#}

with xpl_cid_day as (
    select
        f.dt,
        f.cid,
        sum(f.expl_server_imps) as imp,
        sum(f.expl_client_imps) as cs_imp,
        sum(f.expl_client_clicks) as clk
    from {{ ref('ctr_exploration_daily_feed_client') }} as f
    group by 1, 2
),

xpl_base as (
    select
        a.dt,
        sum(a.imp) as imp,
        sum(a.cs_imp) as cs_imp,
        sum(a.clk) as clk,
        approx_percentile(a.cs_imp, 0.25) as cs_imp_p25,
        approx_percentile(a.cs_imp, 0.75) as cs_imp_p75,
        approx_percentile(a.cs_imp, 0.9) as cs_imp_p90,
        count(distinct a.cid) as n_pid,
        count(
            distinct case
                when a.cs_imp > 0 then a.cid
                else null
            end
        ) as n_cs_pid
    from xpl_cid_day as a
    group by 1
),

platform_base as (
    select
        m.dt,
        count(distinct m.product_id) as n_platform_pid,
        count(
            distinct case
                when m.cs_impressions > 0 then m.product_id
                else null
            end
        ) as n_platform_cs_pid,
        sum(m.impressions) as platform_ss_imp,
        sum(m.product_views) as platform_clk,
        sum(m.cs_impressions) as platform_cs_imp
    from {{ ref('daily_commerce_product_metrics') }} as m
    where m.impressions > 0
    group by 1
)

select
    cast(t1.dt as varchar) as exploration_ctr_funnel_day_id,
    t1.dt,
    cast(t1.dt as varchar) as dt_key,
    t1.imp,
    t1.cs_imp,
    t1.clk,
    t1.cs_imp_p25,
    t1.cs_imp_p75,
    t1.cs_imp_p90,
    t1.n_pid,
    t1.n_cs_pid,
    t2.n_platform_pid,
    t2.n_platform_cs_pid,
    t2.platform_clk,
    t2.platform_cs_imp,
    t2.platform_ss_imp
from xpl_base as t1
left join platform_base as t2
    on t1.dt = t2.dt
