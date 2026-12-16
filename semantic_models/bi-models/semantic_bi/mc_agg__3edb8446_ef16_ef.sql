{{ config(materialized='view') }}

{#
  Tableau logical view: Consumer Data / Micro Collection Dashboard / Custom SQL Query.
  Grain: one row per (client, country_code, dt) for Micro Collection (page_id = '20')
  feed-tile activity, with pre-aggregated impression/click/a2c/order funnel measures
  and distinct user counts (DAU / click / a2c / buyer).

  Implements catalog view.sql over Hive refs:
    wish.feed_tile_interactions_detail (impressions/clicks)
    LEFT JOIN wish.add_to_cart_data_detail (a2c)
      on collection_id + client + user_id + dt
    LEFT JOIN (fct_transaction_variations INNER JOIN a2c, 30-day attribution)
      on collection_id + client + user_id + dt

  View-definition filters kept:
    page_id = '20'
    collection_id exclusions (hidden_treasures_2_15_24, refresh_top10_1_30_24,
      grandpa_ray_picks_24)
    is_ltd_product = 'false' on transactions

  Extract windows dt >= 2024-01-01 (feed/a2c) and dt >= 2023-10-01 (txn)
  are left as query-time filters.

  Catalog:
  semantic_layer/prompts/src/tableau/consumer_data/micro_collection_dashboard/mc_agg__3edb8446_ef16_ef.json
#}

select
    concat(
        coalesce(a.client, ''),
        '|',
        coalesce(a.country_code, ''),
        '|',
        cast(a.dt as varchar)
    ) as mc_agg_id,

    a.client as client,
    a.country_code as country_code,
    a.dt as dt,

    sum(a.impression) as impression,
    sum(a.click) as click,
    sum(b.a2c) as a2c,
    sum(txn_a2c_attr.orders) as orders,
    sum(txn_a2c_attr.transactions) as transactions,
    sum(txn_a2c_attr.gmv) as gmv,
    sum(txn_a2c_attr.revenue) as revenue,
    sum(txn_a2c_attr.quantity) as quantity,
    count(distinct a.user_id) as num_user_imp,
    count(distinct case when a.click >= 1 then a.user_id else null end) as num_user_click,
    count(distinct b.user_id) as num_user_a2c,
    count(distinct txn_a2c_attr.user_id) as num_buyer

from (
    select
        cast(json_extract(page_field, '$.collection_id') as varchar) as collection_id,
        client,
        user_id,
        dt,
        max_by(country_code, event_time) as country_code,
        sum(case when action = 'impression' then 1 else 0 end) as impression,
        sum(case when action = 'clicked' then 1 else 0 end) as click
    from {{ ref('feed_tile_interactions_detail') }}
    where page_id = '20'
      and collection_id not in (
          'hidden_treasures_2_15_24',
          'refresh_top10_1_30_24',
          'grandpa_ray_picks_24'
      )
    group by 1, 2, 3, 4
) as a
left join (
    select
        cast(json_extract(page_fields, '$.collection_id') as varchar) as collection_id,
        client,
        user_id,
        dt,
        sum(1) as a2c
    from {{ ref('add_to_cart_data_detail') }}
    where page_id = '20'
      and collection_id not in (
          'hidden_treasures_2_15_24',
          'refresh_top10_1_30_24',
          'grandpa_ray_picks_24'
      )
    group by 1, 2, 3, 4
) as b
    on a.collection_id = b.collection_id
   and a.client = b.client
   and a.user_id = b.user_id
   and a.dt = b.dt
left join (
    select
        a2c.user_id,
        a2c.client,
        a2c.collection_id,
        t.dt as dt,
        count(distinct t.order_id) as orders,
        count(distinct t.transaction_id) as transactions,
        sum(t.gmv_variation) as gmv,
        sum(t.revenue) as revenue,
        sum(t.quantity) as quantity
    from (
        select
            dt as dt,
            transaction_timestamp,
            order_id,
            user_id,
            transaction_id,
            product_id,
            case
                when client = 0 then 'web'
                when client = 1 then 'iosapp'
                when client = 2 then 'ipadapp'
                when client = 3 then 'androidapp'
                when client = 4 then 'mobileweb'
            end as client,
            sum(gmv_variation) as gmv_variation,
            sum(raw_revenue_variation) as revenue,
            sum(quantity) as quantity
        from {{ ref('fct_transaction_variations') }}
        where is_ltd_product = 'false'
        group by 1, 2, 3, 4, 5, 6, 7
    ) as t
    inner join (
        select
            split_part(
                cast(json_extract(page_fields, '$.collection_id') as varchar),
                '?',
                1
            ) as collection_id,
            module_type,
            client,
            user_id,
            product_id,
            dt
        from {{ ref('add_to_cart_data_detail') }} as a
        where page_id = '20'
          and collection_id not in (
              'hidden_treasures_2_15_24',
              'refresh_top10_1_30_24',
              'grandpa_ray_picks_24'
          )
        group by 1, 2, 3, 4, 5, 6
    ) as a2c
        on a2c.user_id = t.user_id
       and a2c.product_id = t.product_id
       and (
           date(a2c.dt) between date_add('day', -30, date(t.dt)) and date(t.dt)
       )
    group by 1, 2, 3, 4
) as txn_a2c_attr
    on a.collection_id = txn_a2c_attr.collection_id
   and a.client = txn_a2c_attr.client
   and a.user_id = txn_a2c_attr.user_id
   and a.dt = txn_a2c_attr.dt

group by 1, 2, 3, 4
