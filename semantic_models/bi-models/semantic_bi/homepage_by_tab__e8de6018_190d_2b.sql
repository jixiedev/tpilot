{{ config(materialized='view') }}

{#
  Tableau logical view: Consumer Data / Discovery Overview Dashboard / Custom SQL Query.
  Grain: one row per (dt, sub_page_type) for Home page tabs, with summed funnel
  measures and count-distinct DAU (num_dau / user_with_imp).
  Implements Tableau Custom SQL over hive.consumer daily_user_page_module_activity
  via ref(). Extract window (dt >= 2023-07-07) is left as a query-time filter.
  Commented left join to core_data.fct_dau_w_bots is not active in view.sql;
  client / user_type / country_code are literal 'na' placeholders.
#}

select
    concat(
        cast(a.dt as varchar),
        '|',
        coalesce(upper(a.subpage_type), '')
    ) as homepage_by_tab_id,

    a.dt,
    upper(a.subpage_type) as sub_page_type,
    cast('na' as varchar) as client,
    cast('na' as varchar) as user_type,
    cast('na' as varchar) as country_code,

    sum(a.num_impression) as num_impression,
    sum(a.num_click) as num_click,
    sum(a.num_a2c) as a2c,
    sum(a.num_order) as num_order,
    sum(a.num_txn) as num_txn,
    sum(a.gmv) as gmv,
    sum(a.revenue) as revenue,
    count(distinct a.user_id) as num_dau

from {{ ref('daily_user_page_module_activity') }} as a
where a.page_type = 'Home'
group by 1, 2, 3, 4, 5, 6
