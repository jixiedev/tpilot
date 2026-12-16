{{ config(materialized='view') }}

{#
  Tableau logical view: Consumer Data / consignment / Custom SQL Query.
  Grain: one row per consignment-eligible product (consignment_pid ↔
  original_pid) × activity slice (dt, client, page_type, if_product_tray)
  with pre-aggregated funnel metrics for both the consignment PID and its
  mapped original PID (impressions, clicks, add-to-carts, txns, orders,
  gmv, refunds). Implements catalog view.sql over Hive refs.
  Extract window dt >= 2023-09-01 (and the ATC attribution floor
  dt >= 2023-08-01) is left as a query-time filter.
  Catalog: semantic_layer/prompts/src/tableau/consumer_data/consignment/sale__81342159_92f4_3c.json
#}

with pid as (
    select
        case
            when a.consignment_original_pid is not null then 'y'
            else 'n'
        end as if_has_original_pid,
        a.consignment_original_pid as original_pid,
        a._id as consignment_pid
    from {{ ref('dim_all_products') }} as a
    where a.is_consignment_eligible = 'true'
),

original_imp_click as (
    select
        fti.product_id,
        fti.client,
        coalesce(fti.page_type, 'unclassified') as page_type,
        fti.dt,
        case
            when coalesce(fti.page_type, 'unclassified') = 'Home'
                and fti.module_type = 'Product Row'
                and fti.collection_id is not null
            then 'y'
            else 'n'
        end as if_product_tray,
        sum(case when fti.action in ('impression') then 1 else 0 end) as num_impression,
        sum(case when fti.action = 'clicked' then 1 else 0 end) as num_click
    from {{ ref('feed_tile_interactions_detail') }} as fti
    where (fti.module_id != '4' or fti.module_id is null)  -- Exclude Collection Tile
      and fti.product_id in (select p.original_pid from pid as p)
    group by 1, 2, 3, 4, 5
),

original_a2c as (
    select
        atc.product_id,
        atc.client,
        coalesce(atc.page_type, 'unclassified') as page_type,
        atc.dt,
        case
            when coalesce(atc.page_type, 'unclassified') = 'Home'
                and atc.module_type = 'Product Row'
                and atc.collection_id is not null
            then 'y'
            else 'n'
        end as if_product_tray,
        sum(1) as num_a2c
    from {{ ref('add_to_cart_data_detail') }} as atc
    where atc.product_id in (select p.original_pid from pid as p)
    group by 1, 2, 3, 4, 5
),

original_txn as (
    select
        a.user_id,
        a.product_id,
        a.variation_id,
        a.transaction_id,
        a.order_id,
        a.gmv_variation,
        a.raw_revenue_variation,
        a.quantity,
        coalesce(max_by(c.page_type, c.dt), 'unclassified') as page_type_a2c,
        max(c.dt) as dt_a2c,
        a.dt,
        case
            when a.client = 0 then 'web'
            when a.client = 1 then 'iosapp'
            when a.client = 3 then 'androidapp'
            when a.client = 4 then 'mobileweb'
            else 'other'
        end as client,
        b.refund_amount,
        c.if_product_tray
    from {{ ref('fct_transaction_variations') }} as a
    left join (
        select
            ftd.refund_amount,
            ftd.c_transaction_id,
            ftd.variation_id
        from {{ ref('fact_trans_detail') }} as ftd
    ) as b
        on a.variation_id = b.variation_id
       and a.transaction_id = b.c_transaction_id
    left join (
        select
            atc.user_id,
            atc.variation_id,
            atc.page_type,
            case
                when coalesce(atc.page_type, 'unclassified') = 'Home'
                    and atc.module_type = 'Product Row'
                    and atc.collection_id is not null
                then 'y'
                else 'n'
            end as if_product_tray,
            atc.dt
        from {{ ref('add_to_cart_data_detail') }} as atc
        group by 1, 2, 3, 4, 5
    ) as c
        on a.user_id = c.user_id
       and a.variation_id = c.variation_id
       and (
            date(c.dt) between date_add('day', -30, date(a.dt)) and date(a.dt)
       )
    where a.product_id in (select p.original_pid from pid as p)
    group by 1, 2, 3, 4, 5, 6, 7, 8, a.dt, 12, 13, 14
),

original_txn_agg as (
    select
        ot.product_id,
        ot.page_type_a2c,
        ot.client,
        ot.dt,
        ot.if_product_tray,
        count(distinct ot.transaction_id) as num_txn,
        count(distinct ot.order_id) as num_order,
        sum(ot.gmv_variation) as gmv,
        sum(ot.raw_revenue_variation) as revenue,
        sum(ot.refund_amount) as refund_amount
    from original_txn as ot
    group by 1, 2, 3, 4, 5
),

original_final as (
    select
        coalesce(a.product_id, b.product_id, c.product_id) as product_id,
        coalesce(a.page_type, b.page_type, c.page_type_a2c) as page_type,
        coalesce(a.client, b.client, c.client) as client,
        coalesce(a.if_product_tray, b.if_product_tray, c.if_product_tray) as if_product_tray,
        cast('true' as varchar) as product_tile_flag,
        a.num_impression,
        a.num_click,
        b.num_a2c,
        c.num_txn,
        c.num_order,
        c.gmv,
        c.refund_amount,
        coalesce(a.dt, b.dt, c.dt) as dt
    from original_imp_click as a
    full outer join original_a2c as b
        on a.product_id = b.product_id
       and a.page_type = b.page_type
       and a.client = b.client
       and a.dt = b.dt
    full outer join original_txn_agg as c
        on a.product_id = c.product_id
       and a.page_type = c.page_type_a2c
       and a.client = c.client
       and a.if_product_tray = c.if_product_tray
       and a.dt = c.dt
),

new_imp_click as (
    select
        fti.product_id,
        fti.client,
        coalesce(fti.page_type, 'unclassified') as page_type,
        fti.dt,
        case
            when coalesce(fti.page_type, 'unclassified') = 'Home'
                and fti.module_type = 'Product Row'
                and fti.collection_id is not null
            then 'y'
            else 'n'
        end as if_product_tray,
        sum(case when fti.action in ('impression') then 1 else 0 end) as num_impression,
        sum(case when fti.action = 'clicked' then 1 else 0 end) as num_click
    from {{ ref('feed_tile_interactions_detail') }} as fti
    where (fti.module_id != '4' or fti.module_id is null)  -- Exclude Collection Tile
      and fti.product_id in (select p.consignment_pid from pid as p)
    group by 1, 2, 3, 4, 5
),

new_a2c as (
    select
        atc.product_id,
        atc.client,
        coalesce(atc.page_type, 'unclassified') as page_type,
        atc.dt,
        case
            when coalesce(atc.page_type, 'unclassified') = 'Home'
                and atc.module_type = 'Product Row'
                and atc.collection_id is not null
            then 'y'
            else 'n'
        end as if_product_tray,
        sum(1) as num_a2c
    from {{ ref('add_to_cart_data_detail') }} as atc
    where atc.product_id in (select p.consignment_pid from pid as p)
    group by 1, 2, 3, 4, 5
),

new_txn as (
    select
        a.user_id,
        a.product_id,
        a.variation_id,
        a.transaction_id,
        a.order_id,
        a.gmv_variation,
        a.raw_revenue_variation,
        a.quantity,
        coalesce(max_by(c.page_type, c.dt), 'unclassified') as page_type_a2c,
        max(c.dt) as dt_a2c,
        a.dt,
        case
            when a.client = 0 then 'web'
            when a.client = 1 then 'iosapp'
            when a.client = 3 then 'androidapp'
            when a.client = 4 then 'mobileweb'
            else 'other'
        end as client,
        b.refund_amount,
        c.if_product_tray
    from {{ ref('fct_transaction_variations') }} as a
    left join (
        select
            ftd.refund_amount,
            ftd.c_transaction_id,
            ftd.variation_id
        from {{ ref('fact_trans_detail') }} as ftd
    ) as b
        on a.variation_id = b.variation_id
       and a.transaction_id = b.c_transaction_id
    left join (
        select
            atc.user_id,
            atc.variation_id,
            atc.page_type,
            case
                when coalesce(atc.page_type, 'unclassified') = 'Home'
                    and atc.module_type = 'Product Row'
                    and atc.collection_id is not null
                then 'y'
                else 'n'
            end as if_product_tray,
            atc.dt
        from {{ ref('add_to_cart_data_detail') }} as atc
        group by 1, 2, 3, 4, 5
    ) as c
        on a.user_id = c.user_id
       and a.variation_id = c.variation_id
       and (
            date(c.dt) between date_add('day', -30, date(a.dt)) and date(a.dt)
       )
    where a.product_id in (select p.consignment_pid from pid as p)
    group by 1, 2, 3, 4, 5, 6, 7, 8, a.dt, 12, 13, 14
),

new_txn_agg as (
    select
        nt.product_id,
        nt.page_type_a2c,
        nt.dt,
        nt.client,
        nt.if_product_tray,
        count(distinct nt.transaction_id) as num_txn,
        count(distinct nt.order_id) as num_order,
        sum(nt.gmv_variation) as gmv,
        sum(nt.raw_revenue_variation) as revenue,
        sum(nt.refund_amount) as refund_amount
    from new_txn as nt
    group by 1, 2, 3, 4, 5
),

new_final as (
    select
        coalesce(a.client, b.client, c.client) as client,
        coalesce(a.product_id, b.product_id, c.product_id) as product_id,
        coalesce(a.page_type, b.page_type, c.page_type_a2c) as page_type,
        coalesce(a.if_product_tray, b.if_product_tray, c.if_product_tray) as if_product_tray,
        cast('true' as varchar) as product_tile_flag,
        a.num_impression,
        a.num_click,
        b.num_a2c,
        c.num_txn,
        c.num_order,
        c.gmv,
        c.refund_amount,
        coalesce(a.dt, b.dt, c.dt) as dt
    from new_imp_click as a
    full outer join new_a2c as b
        on a.product_id = b.product_id
       and a.page_type = b.page_type
       and a.client = b.client
       and a.dt = b.dt
    full outer join new_txn_agg as c
        on a.product_id = c.product_id
       and a.page_type = c.page_type_a2c
       and a.client = c.client
       and a.if_product_tray = c.if_product_tray
       and a.dt = c.dt
)

select
    concat(
        coalesce(pid.consignment_pid, ''),
        '|',
        coalesce(pid.original_pid, ''),
        '|',
        coalesce(cast(coalesce(original_final.dt, new_final.dt) as varchar), ''),
        '|',
        coalesce(coalesce(original_final.client, new_final.client), ''),
        '|',
        coalesce(coalesce(original_final.page_type, new_final.page_type), ''),
        '|',
        coalesce(
            coalesce(original_final.if_product_tray, new_final.if_product_tray),
            ''
        )
    ) as sale_row_id,

    coalesce(original_final.dt, new_final.dt) as dt,
    coalesce(original_final.client, new_final.client) as client,
    coalesce(original_final.page_type, new_final.page_type) as page_type,
    coalesce(original_final.if_product_tray, new_final.if_product_tray) as if_product_tray,
    pid.if_has_original_pid,
    pid.original_pid,
    pid.consignment_pid,
    cast('N/A' as varchar) as na_label,
    original_final.num_impression as original_imp,
    original_final.num_click as original_clicks,
    original_final.num_a2c as original_add_to_carts,
    original_final.num_txn as original_txn,
    original_final.num_order as original_orders,
    original_final.gmv as original_gmv,
    original_final.refund_amount as original_refund_amount,
    new_final.num_impression as imp,
    new_final.num_click as clicks,
    new_final.num_a2c as add_to_carts,
    new_final.num_txn as txn,
    new_final.num_order as orders,
    new_final.gmv as gmv,
    new_final.refund_amount as refund_amount

from pid
left join new_final
    on pid.consignment_pid = new_final.product_id
full outer join original_final
    on pid.original_pid = original_final.product_id
   and original_final.dt = new_final.dt
   and original_final.page_type = new_final.page_type
   and original_final.client = new_final.client
   and original_final.if_product_tray = new_final.if_product_tray
where pid.consignment_pid is not null
