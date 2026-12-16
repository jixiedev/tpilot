{{ config(materialized='view') }}

{#
  Logical Tableau view — Tax / Monthly State/City Tax Reports / Custom SQL Query
  (oh_or_wa_sales). Catalog view.sql aggregates analytics.daily_rev_tahoe to
  order_approved_date × shipping_country × normalized shipping_state (OH / OR /
  WA) with SUM of GMV, gift card, discounts, net, Wish Cash, paid merchant,
  merchant-eat cost, tax cost/amount, commission, and WA-rate tax_owed.

  This model keeps approved commerce-line grain so MetricFlow sum + group-by
  reproduces that rollup. Population filters that define who is counted are
  baked in (shipping_country = US and OH/OR/WA state). Extract / partition
  windows (dt >= 2021-12-01, order_approved_date >= 2022-01-01) are query-time.

  Source catalog:
  semantic_layer/prompts/src/tableau/tax/monthly_state_city_tax_reports/oh_or_wa_sales__8a41bcde_925e_b7.json
#}

select
    rev.daily_rev_line_id,

    cast(
        date_format(
            from_unixtime(rev.order_approved_time, 'America/Los_Angeles'),
            '%Y-%m-%d'
        ) as date
    ) as order_approved_date,

    rev.shipping_country,

    case
        when lower(rev.shipping_state) = 'washington'
            or lower(rev.shipping_state) = 'wa'
            then 'Washington'
        when lower(rev.shipping_state) = 'oregon'
            or lower(rev.shipping_state) = 'or'
            then 'Oregon'
        when lower(rev.shipping_state) = 'ohio'
            or lower(rev.shipping_state) = 'oh'
            then 'Ohio'
    end as shipping_state,

    rev.price_before_promotions + rev.shipping_before_promotions as gmv,
    rev.giftcard_amount as giftcard,
    rev.discount_amount as discounts,
    rev.net_amount,
    rev.wishcash_usage,
    rev.paid_merchant_usd,
    rev.merchant_eat_cost_amount_usd,
    rev.tax_cost,
    rev.tax_amount,
    rev.price_before_promotions
        + rev.shipping_before_promotions
        - rev.paid_merchant_usd
        - rev.merchant_eat_cost_amount_usd as commission_amount,
    (
        rev.price_before_promotions
        + rev.shipping_before_promotions
        - rev.paid_merchant_usd
        - rev.merchant_eat_cost_amount_usd
    ) * 0.0175 as tax_owed,

    rev.dt

from {{ ref('daily_rev_tahoe') }} as rev
where rev.shipping_country = 'US'
  and (
      lower(rev.shipping_state) = 'washington'
      or lower(rev.shipping_state) = 'wa'
      or lower(rev.shipping_state) = 'oregon'
      or lower(rev.shipping_state) = 'or'
      or lower(rev.shipping_state) = 'ohio'
      or lower(rev.shipping_state) = 'oh'
  )
