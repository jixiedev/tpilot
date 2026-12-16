{{ config(materialized='view') }}

{#
  Tableau logical view: Merchandising / Live Campaign Monitoring / Custom SQL Query.

  Grain: one row per (collection_id, client, country_code) with pre-aggregated
  product impressions/clicks, A2C, click-attributed GMV/orders/quantity, and
  distinct homepage module click/impression users, plus campaign start/end dates
  and a derived module label. Excludes catland collections; keeps only campaigns
  with start_date <= current_date (live / started).

  Implements catalog view.sql over Hive refs. FULL OUTER JOIN chain and
  imp.* join keys preserved for Tableau parity (including known null-side
  match quirks of joining subsequent legs to imp columns).

  Catalog:
  semantic_layer/prompts/src/tableau/merchandising/live_campaign_monitoring/live_campaign_metrics__feb42bf1_8097_64.json
#}

with mapping as (
    select distinct
        dump.collection_id,
        dump.campaign_id,
        dump.module_type
    from {{ ref('dim_merch_campaign_1ss_dump') }} as dump
    where dump.dt in (
        select max(dump2.dt)
        from {{ ref('dim_merch_campaign_1ss_dump') }} as dump2
    )
),

imp as (
    select
        pm.client,
        pm.country_code,
        trim(pm.collection_id) as collection_id,
        sum(pm.num_product_impression) as num_product_impression,
        sum(pm.num_product_click) as num_product_click
    from {{ ref('merch_live_campaigns_product_metrics') }} as pm
    where pm.collection_id not like 'catland%'
    group by 1, 2, 3
),

a2c as (
    select
        a2c_m.client,
        a2c_m.country_code,
        trim(a2c_m.collection_id) as collection_id,
        sum(a2c_m.a2c) as a2c
    from {{ ref('merch_live_campaigns_a2c_metrics') }} as a2c_m
    where a2c_m.collection_id not like 'catland%'
    group by 1, 2, 3
),

gmv as (
    select
        gmv_m.client,
        gmv_m.country_code,
        trim(gmv_m.collection_id) as collection_id,
        sum(gmv_m.orders) as orders,
        sum(gmv_m.gmv) as gmv,
        sum(gmv_m.quantity) as quantity
    from {{ ref('merch_live_campaigns_click_gmv') }} as gmv_m
    where gmv_m.collection_id not like 'catland%'
    group by 1, 2, 3
),

homepage_user as (
    select
        hm.user_id,
        hm.client,
        hm.country_code,
        trim(hm.collection_id) as collection_id,
        sum(hm.user_impression) as user_impression,
        sum(hm.user_click) as user_click
    from {{ ref('merch_live_campaigns_homepage_metrics') }} as hm
    group by 1, 2, 3, 4
),

homepage as (
    select
        hu.collection_id,
        hu.client,
        hu.country_code,
        count(distinct case when hu.user_click >= 1 then hu.user_id else null end) as user_click,
        count(distinct case when hu.user_impression >= 1 then hu.user_id else null end) as user_impression
    from homepage_user as hu
    group by 1, 2, 3
),

metrics as (
    select
        coalesce(
            imp.collection_id,
            a2c.collection_id,
            gmv.collection_id,
            homepage.collection_id
        ) as collection_id,
        coalesce(
            imp.client,
            a2c.client,
            gmv.client,
            homepage.client
        ) as client,
        coalesce(
            imp.country_code,
            a2c.country_code,
            gmv.country_code,
            homepage.country_code
        ) as country_code,
        case
            when imp.collection_id in (
                select distinct mapping.collection_id
                from mapping
                where mapping.module_type = 'new_top_promo_banner'
            ) then 'Banner'
            when imp.collection_id in (
                select distinct mapping.collection_id
                from mapping
                where mapping.module_type = 'trending_favorites'
            ) then 'Product Tray'
            when imp.collection_id in (
                select distinct mapping.collection_id
                from mapping
                where mapping.module_type = 'tabbed_module'
            ) then 'Tabbed Module'
            when imp.collection_id in (
                select distinct pm2.collection_id
                from {{ ref('merch_live_campaigns_product_metrics') }} as pm2
                where pm2.module = 'product_tray'
            ) then 'Product Tray'
            when imp.collection_id in (
                select distinct pm3.collection_id
                from {{ ref('merch_live_campaigns_product_metrics') }} as pm3
                where pm3.module = 'tabbed_module'
            ) then 'Tabbed Module'
        end as module,
        imp.num_product_impression,
        imp.num_product_click,
        a2c.a2c,
        gmv.gmv,
        gmv.orders,
        gmv.quantity,
        homepage.user_click,
        homepage.user_impression
    from imp
    full outer join a2c
        on a2c.client = imp.client
       and a2c.country_code = imp.country_code
       and a2c.collection_id = imp.collection_id
    full outer join gmv
        on gmv.client = imp.client
       and gmv.country_code = imp.country_code
       and gmv.collection_id = imp.collection_id
    full outer join homepage
        on homepage.client = imp.client
       and homepage.country_code = imp.country_code
       and homepage.collection_id = imp.collection_id
),

pre_insert as (
    select
        metrics.collection_id,
        metrics.client,
        metrics.country_code,
        metrics.module,
        metrics.num_product_impression,
        metrics.num_product_click,
        metrics.a2c,
        metrics.gmv,
        metrics.orders,
        metrics.quantity,
        metrics.user_click,
        metrics.user_impression,
        try_cast(lc.start_date as date) as start_date,
        try_cast(lc.end_date as date) as end_date,
        date_diff(
            'day',
            try_cast(lc.start_date as date),
            current_date
        ) as duration,
        current_timestamp as refresh_time
    from metrics
    left join {{ ref('merch_live_campaigns') }} as lc
        on metrics.collection_id = lc.collection_id
)

select
    pre_insert.collection_id,
    pre_insert.client,
    pre_insert.country_code,
    pre_insert.module,
    pre_insert.num_product_impression,
    pre_insert.num_product_click,
    pre_insert.a2c,
    pre_insert.gmv,
    pre_insert.orders,
    pre_insert.quantity,
    pre_insert.user_click,
    pre_insert.user_impression,
    pre_insert.start_date,
    pre_insert.end_date,
    pre_insert.duration,
    pre_insert.refresh_time
from pre_insert
where pre_insert.start_date <= current_date
