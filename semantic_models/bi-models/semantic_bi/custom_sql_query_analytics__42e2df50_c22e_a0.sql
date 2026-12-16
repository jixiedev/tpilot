{{ config(materialized='view') }}

{#
  Logical Tableau view — Revenue / DailyRevenueGrowBooking_Tahoe /
  custom_sql_query (analytics).

  Catalog view.sql SELECT DISTINCT * from analytics.daily_rev_tahoe
  (dt >= 2022-08-01), LEFT JOINs a day×currency FX rate from
  core_data.dim_currency_conversion_rate (ObjectId-derived Pacific day),
  then aggregates to the catalog dimension grain with SUM of booking /
  cancel / tax / cost measures and localized_gmv (FX-converted).

  This model keeps commerce-line grain after the FX enrich so MetricFlow
  SUM + group-by reproduces that rollup. Extract window dt >= 2022-08-01
  and Tableau DateRange parameters are query-time filters.

  Source catalog:
  semantic_layer/prompts/src/tableau/revenue/dailyrevenuegrowbooking_tahoe/custom_sql_query_analytics__42e2df50_c22e_a0.json
#}

with fx_rates as (
    select
        date_trunc(
            'day',
            from_unixtime(
                cast(
                    from_base(substr(fx.conversion_table_id, 1, 8), 16) as bigint
                ),
                'America/Los_Angeles'
            )
        ) as conversion_date,
        ltrim(rtrim(fx.currency_code)) as currency_code,
        max_by(
            cast(fx.conversion_rate as double),
            fx.conversion_table_id
        ) as c_conversion_rate
    from {{ ref('dim_currency_conversion_rate') }} as fx
    group by 1, 2
),

daily_rev as (
    select distinct
        c.daily_rev_line_id,
        c.merchant_id,
        c.transaction_id,
        c.is_bnpl,
        c.payment_method,
        c.transaction_time,
        c.order_approved_time,
        c.currency,
        c.is_wish_express,
        c.is_free_gift,
        c.original_category,
        c.updated_category,
        c.is_eea,
        c.merchant_country,
        c.transaction_state,
        c.country_code,
        c.country_state,
        c.merchant_source_currency,
        c.is_wish_owned,
        c.cancelretry_ind,
        c.shopify_none,
        c.is_cancelled,
        c.quantity,
        c.price_before_promotions,
        c.shipping_before_promotions,
        c.flat_rate_shipping,
        c.net_amount,
        c.wishcash_usage,
        c.refund_amount,
        c.paid_merchant_usd,
        c.merchant_cost,
        c.merchant_shipping_cost,
        c.merchant_eat_cost_amount_usd,
        c.discount_amount,
        c.giftcard_amount,
        c.tax_amount,
        c.tax_cost,
        c.tax_fee,
        c.merchant_tax_paid_usd,
        c.merchant_tax_merch_eat_usd,
        c.localized_merchant_tax_paid,
        c.localized_merchant_tax_merch_eat,
        c.localized_merchant_cost,
        c.localized_merchant_shipping_cost,
        c.original_full_cost_no_rebate_usd,
        c.localized_original_full_cost_no_rebate,
        c.retail_delivery_fee_amount,
        c.dt
    from {{ ref('daily_rev_tahoe') }} as c
)

select
    daily_rev.daily_rev_line_id,

    case
        when daily_rev.merchant_id in (
            '5e7402377e1ecc128a982d6e',
            '5e74057071b6fb14363b0457',
            '5e74047e7e1ecc0dc0983290',
            '5e7403107a3af30f8644b1c7',
            '5e7400c071b6fb10c63b0487',
            '5e740339a926830a8092c8ed',
            '5e7401a6c50ae806053304bc',
            '5e73fedd7e1ecc1061982d50',
            '5e73ff73d66da10fb52998f9',
            '5e74048829e7861c9d380ff3'
        ) then 'True'
        else null
    end as phantom_store_mids,

    daily_rev.is_bnpl,
    daily_rev.payment_method,

    cast(
        date_format(
            from_unixtime(
                cast(daily_rev.transaction_time as bigint),
                'America/Los_Angeles'
            ),
            '%Y-%m-%d'
        ) as date
    ) as transaction_time,

    '' as refunded_time,

    cast(
        date_format(
            from_unixtime(
                cast(daily_rev.order_approved_time as bigint),
                'America/Los_Angeles'
            ),
            '%Y-%m-%d'
        ) as date
    ) as order_approved_time,

    date_format(
        from_unixtime(
            cast(daily_rev.order_approved_time as bigint),
            'America/Los_Angeles'
        ),
        '%Y-%m'
    ) as order_approved_month,

    (
        year(
            cast(
                date_format(
                    from_unixtime(
                        cast(daily_rev.order_approved_time as bigint),
                        'America/Los_Angeles'
                    ),
                    '%Y-%m-%d'
                ) as date
            )
        ) * 100
        + month(
            cast(
                date_format(
                    from_unixtime(
                        cast(daily_rev.order_approved_time as bigint),
                        'America/Los_Angeles'
                    ),
                    '%Y-%m-%d'
                ) as date
            )
        )
    ) as order_approved_year_month,

    daily_rev.currency,
    daily_rev.is_wish_express,
    daily_rev.is_free_gift,
    daily_rev.original_category,
    daily_rev.updated_category,
    daily_rev.is_eea,
    daily_rev.merchant_country,

    case
        when daily_rev.transaction_state = 1 then 'APPROVED'
        when daily_rev.transaction_state = 3 then 'SHIPPED'
        when daily_rev.transaction_state = 5 then 'REFUNDED'
        when daily_rev.transaction_state = 12 then 'REQUIRE_REVIEW'
        else 'N/A'
    end as transaction_state,

    daily_rev.country_code,

    case
        when daily_rev.country_code = 'US' then daily_rev.country_state
        else ''
    end as country_state,

    daily_rev.merchant_source_currency as merchant_currency,

    case
        when daily_rev.merchant_id in (
            '6054a9074ecf1cce47319ac8',
            '6058147b5261272d284c2371',
            '5f8409a749cfaa8f618910f4',
            '606480c650253dd5aa2ffd80',
            '6066b7dd7f174509c1e483aa',
            '60654e2871770239c46c8806',
            '607693364f939a6c04a750c8',
            '607a6cf383be1f3d4db6bd81',
            '5fc8bb96cd06726cefa64bf4',
            '60c3215d8c55251b389a73d0',
            '6080d369843fdf0c8ef526f7',
            '608a0ed3443ef512c47e2528',
            '60949e14a2b167098c1e7ef1',
            '6094c85561f14ae526f33ced',
            '607d16a4f20ad66c8032f592',
            '6095da4fe7bacec49c9d9fa7',
            '60be0576cd70a915c5ac2267',
            '6098b3c7dc77846488ed4d9f',
            '60990f15bed5aa48d3e97b40',
            '60a1e1a2dab67a1b3bf352f5',
            '609e2a2d124dd31d01d9382c',
            '60a1d9aa7dcbb14dcf3e116b',
            '60a1d6f0cef70300441d6742',
            '60ab49f01d950f16c5fc10ea',
            '60ab61045abdf61eff06f476',
            '60a682f4bf2b3fe0bf6d71ab',
            '60ab6881276d2516c39a52d1',
            '60aef12385254f05175858c9',
            '60ab7029c9264b04a53dc385',
            '60bdb44af69e46bf461e95a7',
            '60bda7ed2615acbf2ea22c2b',
            '60a24706dc19b643b5d1f380',
            '60beba3c8a136709cc0fea21',
            '60d04936f77033664b6d5e4c',
            '60a88b450c93bf50d38dac1c',
            '60cb20802127740243234dd8',
            '60cc3ba270c331151d36253e',
            '60d9da2ccfdf4500455ab221',
            '60ebd55cc7e02b62c5c15a86',
            '60ed510f0902e251c0b47591',
            '60e54989324b509841ad4d34',
            '60ee7b3314988f0053bddee9',
            '61121abffa0cac161b3af9f9',
            '60dc187b3ff67a4b57d089cd',
            '6110e2ebed79b0f29de2b441',
            '60f78c71fbf505198762f58e',
            '60fb7376b181bcbc9f0e2ad1',
            '610751cc3d3d272846ad788a',
            '61002c1f9674e32aa73bd880',
            '610cf91d874e2a1b817fa928',
            '61097b1f4b64f9ab8eb74c38',
            '61121735ca81b9258515389e',
            '6110ce747c84a10d433b1c1a',
            '6124764d7923d9678a994704',
            '611b22e732b30ea243db97e6',
            '611f747a02b1cea9aee39ee3',
            '6124be1bc6c877ca7c1b6bdf',
            '612625a906ca7ba1f435b58a',
            '617b8cd18a0110a55fb6cd22',
            '6145842de5c6635c38110c9a',
            '6152c8b9060a8d96e85bb58c',
            '61501fe954768f1b463d077a',
            '6145f8ac2abc4557a190f6c0',
            '617277937eecd8a5cab1e5dc',
            '617ba260b4c0064705e0cce7',
            '6194b5a3e713ec4536b79da6'
        ) then 'DFF'
        else daily_rev.is_wish_owned
    end as wish_owned,

    'na' as is_blue_fusion,
    '' as ship_ind,
    daily_rev.cancelretry_ind,
    daily_rev.shopify_none,

    daily_rev.quantity,

    case
        when daily_rev.is_cancelled is not null then 1
        else 0
    end as canceledorders,

    daily_rev.price_before_promotions,
    daily_rev.shipping_before_promotions,

    coalesce(daily_rev.price_before_promotions, 0)
        + coalesce(daily_rev.shipping_before_promotions, 0) as initialprice,

    daily_rev.flat_rate_shipping,

    case
        when daily_rev.is_cancelled is not null
            then daily_rev.price_before_promotions
                + daily_rev.shipping_before_promotions
        else 0
    end as canceledinitialprice,

    daily_rev.net_amount,
    daily_rev.wishcash_usage,

    case
        when daily_rev.is_cancelled is not null then daily_rev.net_amount
        else 0
    end as cancelednetamount,

    daily_rev.refund_amount,

    case
        when daily_rev.is_cancelled is not null then daily_rev.refund_amount
        else 0
    end as canceledrefundamount,

    daily_rev.paid_merchant_usd as paid_merchant,
    daily_rev.merchant_cost,
    daily_rev.merchant_shipping_cost,
    daily_rev.merchant_eat_cost_amount_usd as merchant_eat_cost_amount,

    coalesce(daily_rev.net_amount, 0)
        - coalesce(daily_rev.paid_merchant_usd, 0)
        - coalesce(daily_rev.merchant_eat_cost_amount_usd, 0) as comm_rev,

    case
        when daily_rev.is_cancelled is not null then daily_rev.paid_merchant_usd
        else 0
    end as canceledpaidmerchant,

    case
        when daily_rev.is_cancelled is not null then daily_rev.merchant_cost
        else 0
    end as canceledmerchant_cost,

    case
        when daily_rev.is_cancelled is not null
            then daily_rev.merchant_shipping_cost
        else 0
    end as canceledmerchant_shipping_cost,

    case
        when daily_rev.is_cancelled is not null
            then daily_rev.merchant_eat_cost_amount_usd
        else 0
    end as canceledmerchanteatcost,

    case
        when daily_rev.is_cancelled is not null
            then coalesce(daily_rev.net_amount, 0)
                - coalesce(daily_rev.paid_merchant_usd, 0)
                - coalesce(daily_rev.merchant_eat_cost_amount_usd, 0)
        else 0
    end as canceledcomm_rev,

    daily_rev.discount_amount as discounts,
    daily_rev.giftcard_amount as giftcard,
    daily_rev.tax_amount,
    daily_rev.tax_cost,
    daily_rev.tax_fee,

    coalesce(daily_rev.price_before_promotions, 0)
        + coalesce(daily_rev.shipping_before_promotions, 0)
        - coalesce(daily_rev.paid_merchant_usd, 0)
        - coalesce(daily_rev.merchant_eat_cost_amount_usd, 0) as revenue,

    daily_rev.paid_merchant_usd as payment_in_usd,
    daily_rev.merchant_tax_paid_usd,
    daily_rev.merchant_tax_merch_eat_usd,
    daily_rev.localized_merchant_tax_paid as merchant_tax_paid_local,
    daily_rev.localized_merchant_tax_merch_eat as merchant_tax_merch_eat_local,

    case
        when daily_rev.merchant_source_currency != 'USD'
            then daily_rev.paid_merchant_usd
        else 0
    end as payment_in_local,

    case
        when daily_rev.merchant_source_currency != 'USD'
            then daily_rev.merchant_eat_cost_amount_usd
        else 0
    end as merchant_eat_cost_in_local,

    daily_rev.merchant_eat_cost_amount_usd as merchant_eat_cost_in_usd,

    0 as wish_express_amt,

    coalesce(daily_rev.merchant_cost, 0)
        + coalesce(daily_rev.merchant_shipping_cost, 0) as full_cost_no_rebate,

    case
        when daily_rev.merchant_source_currency != 'USD'
            then coalesce(daily_rev.localized_merchant_cost, 0)
                + coalesce(daily_rev.localized_merchant_shipping_cost, 0)
        else coalesce(daily_rev.merchant_cost, 0)
            + coalesce(daily_rev.merchant_shipping_cost, 0)
    end as full_cost_no_rebate_local,

    0 as chinapost_subsidy_updated,

    daily_rev.original_full_cost_no_rebate_usd as orig_full_cost_no_rebate,
    daily_rev.localized_original_full_cost_no_rebate
        as orig_localized_full_cost_no_rebate,

    coalesce(daily_rev.localized_merchant_cost, 0)
        + coalesce(daily_rev.localized_merchant_shipping_cost, 0)
        as localized_full_cost_no_rebate,

    (
        coalesce(daily_rev.price_before_promotions, 0) * fx_rates.c_conversion_rate
    )
    + (
        coalesce(daily_rev.shipping_before_promotions, 0)
        * fx_rates.c_conversion_rate
    )
    + (
        coalesce(daily_rev.flat_rate_shipping, 0) * fx_rates.c_conversion_rate
    )
    + (
        coalesce(daily_rev.tax_amount, 0) * fx_rates.c_conversion_rate
    ) as localized_gmv,

    daily_rev.retail_delivery_fee_amount,

    cast(daily_rev.dt as date) as dt

from daily_rev
left join fx_rates
    on daily_rev.currency = fx_rates.currency_code
    and date_trunc(
        'day',
        from_unixtime(
            cast(
                from_base(substr(daily_rev.transaction_id, 1, 8), 16) as bigint
            ),
            'America/Los_Angeles'
        )
    ) = fx_rates.conversion_date
