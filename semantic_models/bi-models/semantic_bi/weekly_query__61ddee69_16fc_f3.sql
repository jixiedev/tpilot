{{ config(materialized='view') }}

{#
  Tableau logical view: Growth DS / EU Playbook / Custom SQL Query.
  Implements catalog view.sql over Hive refs at week × country grain.

  MetricFlow cannot reproduce nested daily→weekly AVG DAU (/7),
  app install/signup INNER JOIN rate, daily funnel rates averaged by
  week, MIN_BY weekly attribution, or repurchase SUM(flag)/COUNT(DISTINCT)
  without matching this Custom SQL pre-aggregation — so the model keeps
  that grain and expression order.

  Extract / workbook windows from view.sql are left as query-time
  filters (not baked in):
    date(dt) >= current_date - interval '6' month
    region in ('NWE','SEE')

  dim_region_country is collapsed (country_code, country_name →
  max(region)) so the multi-snapshot Hive wrapper does not fan out;
  view.sql joined the physical table without an explicit collapse
  (typically partition-pruned to one snapshot).

  Catalog physical_tables omits bi.repurchase_60, but view.sql
  repurchase_60 CTE refs it — included here for parity.

  Source catalog:
  semantic_layer/prompts/src/tableau/growth_ds/eu_playbook/weekly_query__61ddee69_16fc_f3.json
#}

with region_country as (
    select
        country_code,
        country_name,
        max(region) as region
    from {{ ref('core_data__dim_region_country') }}
    group by 1, 2
),

-- AVG DAU: daily distinct users then SUM(daily_dau)/7 by week × country
daily_dau as (
    select
        cast(a.dt as date) as dt,
        j.country_name as country,
        count(distinct a.user_id) as daily_dau
    from {{ ref('fct_dau') }} as a
    inner join region_country as j
        on a.country_code = j.country_code
    group by 1, 2
),

dau as (
    select
        date_trunc('week', dt) as week_start,
        country,
        sum(daily_dau) / 7.0000 as dau,
        sum(daily_dau) as daily_dau_sum
    from daily_dau
    group by 1, 2
),

-- App signups / app installs → signup_by_install_rate
app_installs as (
    select
        date_trunc('week', cast(dt as date)) as week_start,
        country_code,
        count(distinct device_id) as installs
    from {{ ref('apps') }}
    where action = 'ping'
    group by 1, 2
),

app_signups as (
    select
        date_trunc('week', cast(a.dt as date)) as week_start,
        a.country_code,
        count(distinct a.user_id) as signups
    from {{ ref('master_users') }} as a
    inner join {{ ref('new_users') }} as b
        on a.user_id = b.user_id
    where (a.likely_bot is null or lower(a.likely_bot) = 'false')
        and a.app_type = 0
        and b.client in ('iosapp', 'ipadapp', 'androidapp')
        and a.is_temporary = 'false'
    group by 1, 2
),

app_signup_install as (
    select
        a.week_start,
        j.country_name as country,
        sum(a.installs) as installs,
        sum(b.signups) as signups
    from app_installs as a
    inner join app_signups as b
        on a.week_start = b.week_start
        and a.country_code = b.country_code
    inner join region_country as j
        on a.country_code = j.country_code
    group by 1, 2
),

-- Commerce metrics at week × country (week from transaction_dt)
commerce as (
    select
        date_trunc('week', cast(ol.transaction_dt as date)) as week_start,
        ol.country_name as country,
        sum(ol.gmv) as gmv,
        sum(ol.mkpl_revenue) as revenue,
        sum(ol.quantity) as quantity,
        sum(
            case when ol.refund_data_mature = 1 then ol.refund_amount else 0 end
        ) as refund_amount,
        sum(
            case when ol.refund_data_mature = 1 then ol.gmv else 0 end
        ) as mature_gmv,
        count(distinct ol.transaction_id) as transactions,
        count(distinct ol.m_transaction_id) as orders,
        count(distinct ol.user_id) as unique_buyers
    from {{ ref('order_level') }} as ol
    group by 1, 2
),

-- Funnel: daily rates then AVG by week
funnel as (
    select
        cast(a.dt as date) as dt,
        j.country_name as country,
        count(distinct a.user_id) as mau,
        count(
            distinct case when a.num_clicks > 0 then a.user_id end
        ) as click_users,
        count(
            distinct case when a.num_a2c_actions > 0 then a.user_id end
        ) as a2c_users
    from {{ ref('fct_dau') }} as a
    inner join region_country as j
        on a.country_code = j.country_code
    group by 1, 2
),

daily_commerce as (
    select
        cast(ol.transaction_dt as date) as dt,
        ol.country_name as country,
        count(distinct ol.user_id) as unique_buyers
    from {{ ref('order_level') }} as ol
    group by 1, 2
),

daily_funnel_metrics as (
    select
        a.dt,
        a.country,
        a.click_users / cast(a.mau as double) as click_rate,
        a.a2c_users / cast(a.click_users as double) as atc_rate,
        b.unique_buyers / cast(a.a2c_users as double) as purchase_rate,
        coalesce(b.unique_buyers / cast(a.mau as double), 0.0000) as cvr
    from funnel as a
    left join daily_commerce as b
        on a.dt = b.dt
        and a.country = b.country
),

funnel_metrics as (
    select
        date_trunc('week', cast(dt as date)) as week_start,
        country,
        avg(click_rate) as click_rate,
        avg(atc_rate) as atc_rate,
        avg(purchase_rate) as purchase_rate,
        avg(cvr) as cvr
    from daily_funnel_metrics
    group by 1, 2
),

-- Marketing spend / attributed GMV
marketing_spend as (
    select
        date_trunc('week', cast(a.dt as date)) as week_start,
        j.country_name as country,
        sum(a.spend) as ads_spend,
        sum(a.gmv) as ads_attr_gmv
    from {{ ref('network_country_dt') }} as a
    inner join region_country as j
        on a.country_code = j.country_code
    group by 1, 2
),

-- Weekly ad-attributed buyers (MIN_BY country/touch, ads touch filter)
weekly_attributed_buyers as (
    select
        a.week_start,
        j.country_name as country,
        sum(a.is_buyer) as attr_buyers
    from (
        select
            date_trunc('week', cast(dua.dt as date)) as week_start,
            dua.user_id,
            min_by(dua.country_code, cast(dua.dt as date)) as country_code,
            min_by(dua.touch_event, cast(dua.dt as date)) as touch_event,
            max(dua.is_buyer) as is_buyer
        from {{ ref('daily_user_attribution') }} as dua
        group by 1, 2
    ) as a
    inner join region_country as j
        on a.country_code = j.country_code
    where a.touch_event in (
        'Engage_Ads',
        'Install_Ads',
        'brand ads',
        'performance ads',
        'Performance_Ads'
    )
    group by 1, 2
),

-- Buyer country for repurchase joins
buyer_country as (
    select
        user_id,
        max(country_name) as country_name
    from {{ ref('order_level') }}
    group by 1
),

-- AVG Cohort Re-Purchase Rate: D1-30
repurchase as (
    select
        date_trunc('week', cast(a.dt as date)) as week_start,
        b.country_name as country,
        sum(a.repurchase_1_30) as repurchase_1_30_sum,
        count(distinct a.user_id) as repurchase_cohort_users
    from {{ ref('repurchase_30') }} as a
    left join buyer_country as b
        on a.user_id = b.user_id
    group by 1, 2
),

-- AVG Cohort Re-Purchase Rate: D1-60
repurchase_60 as (
    select
        date_trunc('week', cast(a.dt as date)) as week_start,
        b.country_name as country,
        sum(a.repurchase_1_60) as repurchase_1_60_sum,
        count(distinct a.user_id) as repurchase_cohort_users_60
    from {{ ref('repurchase_60') }} as a
    left join buyer_country as b
        on a.user_id = b.user_id
    group by 1, 2
),

country_region as (
    select
        country_name,
        max(region) as region
    from region_country
    group by 1
)

select
    a.week_start,
    j.region,
    a.country,

    a.dau,
    a.daily_dau_sum,

    c.installs as app_installs,
    c.signups as app_signups,

    d.gmv,
    d.revenue,
    d.quantity,
    d.refund_amount,
    d.mature_gmv,
    d.transactions,
    d.orders,
    d.unique_buyers,

    f.click_rate as pct_dau_clicked_pdp,
    f.atc_rate as pct_of_clickers_that_a2c,
    f.purchase_rate as pct_of_a2c_users_that_purchased,
    f.cvr as conversion_rate,

    g.ads_spend,
    g.ads_attr_gmv as ad_attr_gmv,

    h.attr_buyers as ad_attr_buyer,

    l.repurchase_1_30_sum,
    l.repurchase_cohort_users,

    m.repurchase_1_60_sum,
    m.repurchase_cohort_users_60

from dau as a
inner join country_region as j
    on a.country = j.country_name
left join app_signup_install as c
    on a.week_start = c.week_start
    and a.country = c.country
left join commerce as d
    on a.week_start = d.week_start
    and a.country = d.country
left join funnel_metrics as f
    on a.week_start = f.week_start
    and a.country = f.country
left join marketing_spend as g
    on a.week_start = g.week_start
    and a.country = g.country
left join weekly_attributed_buyers as h
    on a.week_start = h.week_start
    and a.country = h.country
left join repurchase as l
    on a.week_start = l.week_start
    and a.country = l.country
left join repurchase_60 as m
    on a.week_start = m.week_start
    and a.country = m.country
