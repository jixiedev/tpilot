{{ config(materialized='view') }}

{#
  Tableau logical view: Merchandising / Wish EDIBF Performance Evaluation /
  Custom SQL Query.
  Implements catalog view.sql over Hive wrappers via ref().

  Grain: one row per (dt, region, locale) from region/locale breakdown,
  UNION ALL one row per dt with region='All' and locale='All' (no-breakdown
  daily rollup). Catalog extract window dt >= '2023-04-01' is left as a
  query-time filter (not baked in).

  Calendar helpers (week_of_year, month_of_year, weekday_name) implement
  Tableau DATEPART / DATENAME. Component columns support MetricFlow ratio
  metrics for multi-day rollups. Day-level CTR and gmv_excl_fraud fan out
  across region/locale rows (joined on dt only) — same as view.sql.
#}

with daily_transaction_data as (
    select
        a.dt,
        d.region,
        c.locale,
        count(distinct a.user_id) as daily_buyers,
        round(sum(a.gmv_variation), 0) as gmv,
        count(distinct a.transaction_id) as transactions
    from {{ ref('fct_transaction_variations') }} as a
    left join {{ ref('master_users') }} as b
        on a.user_id = b.user_id
    left join {{ ref('dim_locale_code') }} as c
        on b.locale = cast(c.code as varchar)
    left join {{ ref('dim_all_countries') }} as d
        on a.shipping_country = d.country_code
    group by 1, 2, 3
),

get_daily_funnel_data as (
    select
        aa.dt,
        d.region,
        c.locale,
        count(distinct case when aa.num_clicks > 0 then aa.user_id end) as daily_click_users,
        count(distinct case when aa.num_a2c_actions > 0 then aa.user_id end) as daily_a2c_users,
        count(distinct aa.user_id) as dau
    from {{ ref('fct_dau') }} as aa
    left join {{ ref('dim_locale_code') }} as c
        on upper(aa.locale) = cast(c.label as varchar)
    left join {{ ref('dim_all_countries') }} as d
        on aa.country_code = d.country_code
    group by 1, 2, 3
),

get_daily_funnel_data_guest_users as (
    select
        aaa.dt,
        d.region,
        c.locale,
        count(distinct case when aaa.num_clicks > 0 then aaa.user_id end) as daily_click_users_guest,
        count(distinct case when aaa.num_a2c_actions > 0 then aaa.user_id end) as daily_a2c_users_guest,
        count(distinct aaa.user_id) as dau_guest
    from {{ ref('fct_dau_w_bots') }} as aaa
    left join {{ ref('dim_locale_code') }} as c
        on upper(aaa.locale) = cast(c.label as varchar)
    left join {{ ref('dim_all_countries') }} as d
        on aaa.country_code = d.country_code
    where aaa.user_type not in ('Registered', 'Bot')
    group by 1, 2, 3
),

get_daily_ctr as (
    select
        m.dt,
        sum(m.product_views) as product_views,
        sum(m.impressions) as impressions,
        sum(m.product_views) * 1.000 / sum(m.impressions) * 1.000 as ctr
    from {{ ref('daily_commerce_product_metrics') }} as m
    group by 1
),

txn_gmv as (
    select
        t.dt,
        sum(t.gmv) as gmv_excl_fraud
    from {{ ref('fact_trans_detail') }} as t
    where t.state in (1, 3, 5)
      and (
          t.refund_reason_category not in (4, 17, 40, 54, 1105)
          or t.refund_reason_category is null
      )
    group by 1
),

breakdown as (
    select
        a.dt,
        a.region,
        a.locale,
        c.ctr,
        b.dau,
        b1.dau_guest,
        b1.daily_a2c_users_guest,
        b1.daily_a2c_users_guest * 1.000 / b.dau as a2c_rate_guest,
        b.daily_a2c_users,
        b.daily_a2c_users * 1.000 / b.dau as a2c_rate_registered,
        a.daily_buyers,
        a.daily_buyers * 1.000 / b.dau as conversion_rate,
        a.transactions,
        round(a.gmv / a.transactions, 2) as atv,
        a.gmv,
        d.gmv_excl_fraud,
        -- Additive components for MetricFlow ratio metrics
        b.daily_click_users,
        b1.daily_click_users_guest,
        c.product_views,
        c.impressions
    from daily_transaction_data as a
    left join get_daily_funnel_data as b
        on a.dt = b.dt
        and a.region = b.region
        and a.locale = b.locale
    left join get_daily_funnel_data_guest_users as b1
        on a.dt = b1.dt
        and a.region = b1.region
        and a.locale = b1.locale
    left join get_daily_ctr as c
        on a.dt = c.dt
    left join txn_gmv as d
        on a.dt = d.dt
),

daily_transaction_data0 as (
    select
        a.dt,
        count(distinct a.user_id) as daily_buyers,
        round(sum(a.gmv_variation), 0) as gmv,
        count(distinct a.transaction_id) as transactions
    from {{ ref('fct_transaction_variations') }} as a
    group by 1
),

get_daily_funnel_data0 as (
    select
        f.dt,
        count(distinct case when f.num_clicks > 0 then f.user_id end) as daily_click_users,
        count(distinct case when f.num_a2c_actions > 0 then f.user_id end) as daily_a2c_users,
        count(distinct f.user_id) as dau
    from {{ ref('fct_dau') }} as f
    group by 1
),

get_daily_funnel_data_guest_users0 as (
    select
        g.dt,
        count(distinct case when g.num_clicks > 0 then g.user_id end) as daily_click_users_guest,
        count(distinct case when g.num_a2c_actions > 0 then g.user_id end) as daily_a2c_users_guest,
        count(distinct g.user_id) as dau_guest
    from {{ ref('fct_dau_w_bots') }} as g
    where g.user_type not in ('Registered', 'Bot')
    group by 1
),

get_daily_ctr0 as (
    select
        m.dt,
        sum(m.product_views) as product_views,
        sum(m.impressions) as impressions,
        sum(m.product_views) * 1.000 / sum(m.impressions) * 1.000 as ctr
    from {{ ref('daily_commerce_product_metrics') }} as m
    group by 1
),

daily_no_breakdown as (
    select
        a.dt,
        cast('All' as varchar) as region,
        cast('All' as varchar) as locale,
        c.ctr,
        b.dau,
        b1.dau_guest,
        b1.daily_a2c_users_guest,
        b1.daily_a2c_users_guest * 1.000 / b.dau as a2c_rate_guest,
        b.daily_a2c_users,
        b.daily_a2c_users * 1.000 / b.dau as a2c_rate_registered,
        a.daily_buyers,
        a.daily_buyers * 1.000 / b.dau as conversion_rate,
        a.transactions,
        round(a.gmv / a.transactions, 2) as atv,
        a.gmv,
        d.gmv_excl_fraud,
        b.daily_click_users,
        b1.daily_click_users_guest,
        c.product_views,
        c.impressions
    from daily_transaction_data0 as a
    left join get_daily_funnel_data0 as b
        on a.dt = b.dt
    left join get_daily_funnel_data_guest_users0 as b1
        on a.dt = b1.dt
    left join get_daily_ctr0 as c
        on a.dt = c.dt
    left join txn_gmv as d
        on a.dt = d.dt
),

combined as (
    select
        dt,
        region,
        locale,
        ctr,
        dau,
        dau_guest,
        daily_a2c_users_guest,
        a2c_rate_guest,
        daily_a2c_users,
        a2c_rate_registered,
        daily_buyers,
        conversion_rate,
        transactions,
        atv,
        gmv,
        gmv_excl_fraud,
        daily_click_users,
        daily_click_users_guest,
        product_views,
        impressions
    from breakdown

    union all

    select
        dt,
        region,
        locale,
        ctr,
        dau,
        dau_guest,
        daily_a2c_users_guest,
        a2c_rate_guest,
        daily_a2c_users,
        a2c_rate_registered,
        daily_buyers,
        conversion_rate,
        transactions,
        atv,
        gmv,
        gmv_excl_fraud,
        daily_click_users,
        daily_click_users_guest,
        product_views,
        impressions
    from daily_no_breakdown
)

select
    dt,
    region,
    locale,
    ctr,
    dau,
    dau_guest,
    daily_a2c_users_guest,
    a2c_rate_guest,
    daily_a2c_users,
    a2c_rate_registered,
    daily_buyers,
    conversion_rate,
    transactions,
    atv,
    gmv,
    gmv_excl_fraud,
    daily_click_users,
    daily_click_users_guest,
    product_views,
    impressions,
    -- Tableau DATEPART / DATENAME helpers (avoid reserved names week/month)
    week(dt) as week_of_year,
    month(dt) as month_of_year,
    date_format(dt, '%W') as weekday_name
from combined
