{{ config(materialized='view') }}

{#
  Tableau logical view: Accounting / Daily Revenue Summary Tahoe (1) /
  custom_sql_query (audit).

  Grain: one row per order_approved_day × country_code × lqd_flag ×
  dp_flag × wish_owned × is_wishx × cancelretry_ind × is_bnpl ×
  is_self_inv × is_frs × uni_inventory after LEFT JOINs to pricing,
  fact_trans_detail (hedge/tracking), FRS, and WMS outbound.

  Hive remaps:
    wish.fact_trans_detail.c_transaction_id → transaction_id in hedge CTE
    wishwms tracking_number (already extracted from logistics JSON) replaces
      json_extract(logistics, '$.tracking_number')
    COALESCE(tax_cost, 00) typo in view.sql normalized to COALESCE(..., 0)

  Extract / freshness windows from view.sql are left as query-time filters
  (see config.meta.query_time_filters).

  Source catalog:
  semantic_layer/prompts/src/tableau/accounting/daily_revenue_summary_tahoe_1/audit__93b98736_b3a7_c8.json
#}

with pricing as (
    select
        transaction_id,
        variation_id,
        skip_price_increases
    from {{ ref('commerce_transaction_pricing_info') }}
),

fact_hedge as (
    select
        c_transaction_id as transaction_id,
        variation_id,
        merchant_currency_hedged_exchange_rate,
        tracking_id
    from {{ ref('fact_trans_detail') }}
),

frs as (
    select
        c_transaction_id,
        variation_id,
        order_flat_rate_qualified
    from {{ ref('free_and_flat_rate_shipping') }}
    group by 1, 2, 3
),

base as (
    select
        cast(
            date_format(
                from_unixtime(a.order_approved_time, 'America/Los_Angeles'),
                '%Y-%m-%d'
            ) as date
        ) as order_approved_day,
        a.country_code,
        'Non-LQD' as lqd_flag,
        case
            when b.skip_price_increases = 'true' then 'Non DP'
            else 'DP'
        end as dp_flag,
        a.is_wish_owned as wish_owned,
        case
            when a.merchant_id in (
                '56c397b82fab50172904fe5b', -- WishX Owned Inventory
                '56c39dc13a698c46737d2bfd',
                '56c3a0ce8bd26e0928022355',
                '56c6672adf108f2dc07833d9',
                '5797bb333a698c0ad6ef35a4',
                '5823a51c30879a7acb3cd3fc',
                '5887c77e4e81866033341894',
                '596923cb0e2d8929a231f635',
                '5a677fa5149ff839383eaf85',
                '5b5653804543f458dfe506df'
            ) then 'Inventory'
            when a.merchant_id in (
                '5bd0a13aa8f4bb2739445be4', -- Wish Blue
                '5cb620e19bbb6725d9456752',
                '5cb628f2ef9feb61625e7717',
                '5cb636dda7173671aedef051',
                '5cb63b81d41170670debb234',
                '5cb63fa5d4117067e3ebb28c',
                '5cb64137d411706839ebb244',
                '5cb642e79bbb672e49456914',
                '5cb643fe0a65c11f6893ab77',
                '5cb64595d4117068dfebb206',
                '5cb646810a65c1201e93a90a',
                '5e21d6ac3984042040f82d37', -- Wish Blue Brand
                '5d4df4b61d9a8e5420bcb21c', -- Wish Local
                '5dcda67e8b4e8e29077ef4b0',
                '5e21ca413984041f0ff82b38' -- Wish Select
            ) then 'Wish Blue'
            when a.merchant_id in (
                '5a5312996ecee04e08fc03c1',
                '5aef0afd7824ca5f033956ba',
                '5aef0e191c25002b29fbe8e4',
                '5aef0fe61c25002bc0fbe8f7',
                '5afd7dcf8699ce1bb921b378',
                '5afd80038699ce1ef721adc1',
                '5b07d9a2012875419cf9dfbc',
                '5b07df64c721a9102217230e',
                '5bc6ce2b33d1b4717ac3dbfd',
                '5bc6d428ad3b8564a8de147f',
                '5bc6d6fe55b19519919b8dad',
                '5bc6e61ebe04c358c86c893e',
                '5bc6e867ad3b856412de78ba',
                '5bc6e9a855b19521bc9b8667',
                '5bc6eb2436a559192da7abb8',
                '5bc6f48136a559197ca7d9a2',
                '5bc6f5a81d74391f96a8708f',
                '5bc70506cef15f617855936f',
                '5b61665099a7631966d18586',
                '5b616759d90f991797cceb17',
                '5b61693ae45e40534d4b97a8',
                '5b616a04b30fd524abd58c38',
                '5b616b157f86da30828692c7',
                '5b616c3908596d31ed0095e0',
                '5b616f7bb30fd524abd5a9e9',
                '5b6158211195f016ecfe3505',
                '5b6158ec9f66b24c4fc49ebc',
                '5b615b439f66b25079c4890d',
                '5b6161b9722850143c8892f0',
                '5b6162d4b30fd524abd56622',
                '5b61648ce45e4053cc4b74bf',
                '5b61657ed90f991454ccec7b'
            ) then 'Wish Chain'
            when a.merchant_id in (
                '5d013ea850329a4145d16f2e', -- BargainBrands
                '5cf5c0d1f9a4c07399a8cbf9', -- Brands on Wish
                '5e1e1b79d80ee2198345830e' -- Closette Chic
            ) then 'Brands'
            when a.merchant_id in (
                '5a7bbd3518d92109e2dd4272', -- Self Inventory (Legacy)
                '5a13d5f98cf0ed50dc838018',
                '59ca06c835e73b27044dcf66',
                '5bc0150dcee7f36a9ddde5df',
                '5bc0129782a924203d0443cb',
                '5bbc58857d00341a725d81b4',
                '586ca855ec1a97261dbd0126',
                '59118ad865c3134e54414e9e',
                '586ca80d6142f06b75b144e2',
                '5a13e3b2fd9db8054198677e',
                '5a13d5e67ce75c448aea52eb',
                '598d1d474b913a7772f51a72'
            ) then 'Self Inv'
        end as is_wishx,
        a.cancelretry_ind,
        a.is_bnpl,
        case
            when a.merchant_id not in (
                '56c397b82fab50172904fe5b', -- WishX Owned Inventory
                '56c39dc13a698c46737d2bfd',
                '56c3a0ce8bd26e0928022355',
                '56c6672adf108f2dc07833d9',
                '5797bb333a698c0ad6ef35a4',
                '5823a51c30879a7acb3cd3fc',
                '5887c77e4e81866033341894',
                '596923cb0e2d8929a231f635',
                '5a677fa5149ff839383eaf85',
                '5b5653804543f458dfe506df',
                '5bd0a13aa8f4bb2739445be4', -- Wish Blue
                '5cb620e19bbb6725d9456752',
                '5cb628f2ef9feb61625e7717',
                '5cb636dda7173671aedef051',
                '5cb63b81d41170670debb234',
                '5cb63fa5d4117067e3ebb28c',
                '5cb64137d411706839ebb244',
                '5cb642e79bbb672e49456914',
                '5cb643fe0a65c11f6893ab77',
                '5cb64595d4117068dfebb206',
                '5cb646810a65c1201e93a90a',
                '5e21d6ac3984042040f82d37', -- Wish Blue Brand
                '5d4df4b61d9a8e5420bcb21c', -- Wish Local
                '5dcda67e8b4e8e29077ef4b0',
                '5e21ca413984041f0ff82b38',
                '5a5312996ecee04e08fc03c1',
                '5aef0afd7824ca5f033956ba',
                '5aef0e191c25002b29fbe8e4',
                '5aef0fe61c25002bc0fbe8f7',
                '5afd7dcf8699ce1bb921b378',
                '5afd80038699ce1ef721adc1',
                '5b07d9a2012875419cf9dfbc',
                '5b07df64c721a9102217230e',
                '5bc6ce2b33d1b4717ac3dbfd',
                '5bc6d428ad3b8564a8de147f',
                '5bc6d6fe55b19519919b8dad',
                '5bc6e61ebe04c358c86c893e',
                '5bc6e867ad3b856412de78ba',
                '5bc6e9a855b19521bc9b8667',
                '5bc6eb2436a559192da7abb8',
                '5bc6f48136a559197ca7d9a2',
                '5bc6f5a81d74391f96a8708f',
                '5bc70506cef15f617855936f',
                '5b61665099a7631966d18586',
                '5b616759d90f991797cceb17',
                '5b61693ae45e40534d4b97a8',
                '5b616a04b30fd524abd58c38',
                '5b616b157f86da30828692c7',
                '5b616c3908596d31ed0095e0',
                '5b616f7bb30fd524abd5a9e9',
                '5b6158211195f016ecfe3505',
                '5b6158ec9f66b24c4fc49ebc',
                '5b615b439f66b25079c4890d',
                '5b6161b9722850143c8892f0',
                '5b6162d4b30fd524abd56622',
                '5b61648ce45e4053cc4b74bf',
                '5b61657ed90f991454ccec7b',
                '5d013ea850329a4145d16f2e', -- BargainBrands
                '5cf5c0d1f9a4c07399a8cbf9', -- Brands on Wish
                '5e1e1b79d80ee2198345830e', -- Closette Chic
                '5a7bbd3518d92109e2dd4272', -- Self Inventory (Legacy)
                '5a13d5f98cf0ed50dc838018',
                '59ca06c835e73b27044dcf66',
                '5bc0150dcee7f36a9ddde5df',
                '5bc0129782a924203d0443cb',
                '5bbc58857d00341a725d81b4',
                '586ca855ec1a97261dbd0126',
                '59118ad865c3134e54414e9e',
                '586ca80d6142f06b75b144e2',
                '5a13e3b2fd9db8054198677e',
                '5a13d5e67ce75c448aea52eb',
                '598d1d474b913a7772f51a72'
            ) then 'no'
            else 'yes'
        end as is_self_inv,
        case
            when d.order_flat_rate_qualified = 1 then 'yes'
            else 'no'
        end as is_frs,
        case
            when regexp_extract(e.tracking_number, '[A-Z]+\d+[A-Z]+') is not null
                then 'yes'
            else 'no'
        end as uni_inventory,
        count(distinct a.transaction_id) as num_transactions,
        count(distinct a.order_id) as num_orders,
        sum(
            coalesce(a.price_before_promotions, 0)
            + coalesce(a.shipping_before_promotions, 0)
            + coalesce(a.tax_amount, 0)
            + coalesce(a.flat_rate_shipping, 0)
        ) as gross_gmv,
        sum(a.giftcard_amount) as giftcard,
        sum(a.discount_amount) as discounts,
        sum(a.net_amount) as net_gmv,
        sum(a.localized_merchant_eat_cost_amount) as localized_merchant_eat_cost_amount,
        sum(a.paid_merchant_usd) as paid_merchant_usd,
        sum(a.merchant_eat_cost_amount_usd) as merchant_eat_cost_in_usd,
        sum(
            coalesce(a.tax_cost, 0) + coalesce(a.tbd_remit_amount, 0)
        ) as tax_cost,
        sum(a.merchant_tax_paid_usd) as merchant_tax_paid_usd,
        sum(a.merchant_tax_merch_eat_usd) as merchant_tax_merch_eat_usd,
        sum(a.localized_merchant_tax_merch_eat) as merchant_tax_merch_eat,
        sum(a.original_full_cost_no_rebate_usd) as orig_full_cost_no_rebate,
        sum(
            coalesce(a.merchant_cost, 0) + coalesce(a.merchant_shipping_cost, 0)
        ) as full_cost_no_rebate,
        sum(a.price_before_promotions) as price_gmv,
        sum(a.shipping_before_promotions) as shipping_gmv,
        sum(
            coalesce(a.tax_amount, 0) + coalesce(a.flat_rate_shipping, 0)
        ) as tax_flat_rate_shipping_gmv,
        sum(a.merchant_price * a.quantity) as merchant_price,
        sum(a.merchant_shipping * a.quantity) as merchant_shipping,
        sum(
            case
                when c.merchant_currency_hedged_exchange_rate is not null
                    then a.localized_merchant_eat_cost_amount
                        * c.merchant_currency_hedged_exchange_rate
                else a.merchant_eat_cost_amount_usd
            end
        ) as merchant_eat_cost_in_usd_hedge,
        sum(
            case
                when c.merchant_currency_hedged_exchange_rate is not null
                    then a.localized_paid_merchant
                        * c.merchant_currency_hedged_exchange_rate
                else a.paid_merchant_usd
            end
        ) as paid_merchant_usd_hedge
    from {{ ref('daily_rev_tahoe') }} as a
    left join pricing as b
        on b.transaction_id = a.transaction_id
        and a.variation_id = b.variation_id
    left join fact_hedge as c
        on a.transaction_id = c.transaction_id
        and a.variation_id = c.variation_id
    left join frs as d
        on a.transaction_id = d.c_transaction_id
        and a.variation_id = d.variation_id
    left join {{ ref('wms_outbound_order_dump_cn_mongo') }} as e
        on c.tracking_id = regexp_extract(e.tracking_number, '[A-Z]+\d+[A-Z]+')
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
)

select
    concat(
        cast(order_approved_day as varchar),
        '|',
        coalesce(country_code, ''),
        '|',
        coalesce(lqd_flag, ''),
        '|',
        coalesce(dp_flag, ''),
        '|',
        coalesce(cast(wish_owned as varchar), ''),
        '|',
        coalesce(is_wishx, ''),
        '|',
        coalesce(cast(cancelretry_ind as varchar), ''),
        '|',
        coalesce(cast(is_bnpl as varchar), ''),
        '|',
        coalesce(is_self_inv, ''),
        '|',
        coalesce(is_frs, ''),
        '|',
        coalesce(uni_inventory, '')
    ) as audit_row_id,
    order_approved_day,
    country_code,
    lqd_flag,
    dp_flag,
    wish_owned,
    is_wishx,
    cancelretry_ind,
    is_bnpl,
    is_self_inv,
    is_frs,
    uni_inventory,
    num_transactions,
    num_orders,
    gross_gmv,
    giftcard,
    discounts,
    net_gmv,
    localized_merchant_eat_cost_amount,
    paid_merchant_usd,
    merchant_eat_cost_in_usd,
    tax_cost,
    merchant_tax_paid_usd,
    merchant_tax_merch_eat_usd,
    merchant_tax_merch_eat,
    orig_full_cost_no_rebate,
    full_cost_no_rebate,
    price_gmv,
    shipping_gmv,
    tax_flat_rate_shipping_gmv,
    merchant_price,
    merchant_shipping,
    merchant_eat_cost_in_usd_hedge,
    paid_merchant_usd_hedge,
    (
        coalesce(net_gmv, 0)
        - coalesce(paid_merchant_usd, 0)
        - coalesce(merchant_eat_cost_in_usd, 0)
        - coalesce(tax_cost, 0)
        - coalesce(merchant_tax_paid_usd, 0)
        - coalesce(merchant_tax_merch_eat_usd, 0)
    ) as commission_revenue,
    coalesce(
        (
            coalesce(net_gmv, 0)
            - coalesce(paid_merchant_usd, 0)
            - coalesce(merchant_eat_cost_in_usd, 0)
            - coalesce(tax_cost, 0)
            - coalesce(merchant_tax_paid_usd, 0)
            - coalesce(merchant_tax_merch_eat_usd, 0)
        )
        / (case when net_gmv = 0 then null else net_gmv end),
        0
    ) as take_rate
from base
