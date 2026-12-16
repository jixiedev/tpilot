{{ config(materialized='view') }}

{#
  Tableau logical view: Product Data / Revenue Summary / custom_sql_query.

  Grain: one row per week_start × buyer_region × buyer_country after
  weekly rollup of bi.daily_finance_metrics (avg dau; sum of other
  measures). Matches catalog view.sql pre-aggregation.

  Hive remaps: source column `day` → reporting_day on the Hive wrapper.
  Catalog alias `week` exposed as week_start (MetricFlow reserves week).

  Platform is a workbook CASE over buyer_country (typo 'Great Britian'
  preserved).

  Extract / freshness window from view.sql left as query-time filter:
    reporting_day <= current_date - interval '2' day

  Source catalog:
  semantic_layer/prompts/src/tableau/product_data/revenue_summary/weekly__9d46bd26_ffc9_98.json
#}

select
    concat(
        cast(date_trunc('week', reporting_day) as varchar),
        '|',
        coalesce(buyer_region, ''),
        '|',
        coalesce(buyer_country, '')
    ) as weekly_finance_geo_id,
    cast(date_trunc('week', reporting_day) as date) as week_start,
    buyer_region,
    buyer_country,
    case
        when buyer_country in (
            'Switzerland', 'Germany', 'Italy', 'Great Britian'
        ) then 'Wish-O'
        when buyer_country in (
            'United States of America', 'Canada', 'Japan', 'South Korea'
        ) then 'Wish+'
        when buyer_country in (
            'France',
            'Czech Republic',
            'Netherlands',
            'Norway',
            'Spain',
            'Belgium',
            'Austria',
            'Denmark',
            'Sweden'
        ) then 'ROW 9'
        else 'Other'
    end as platform,
    avg(dau) as dau,
    sum(num_transactions) as num_transactions,
    sum(num_orders) as num_orders,
    sum(gross_gmv) as gross_gmv,
    sum(giftcard) as giftcard,
    sum(discounts) as discounts,
    sum(net_gmv) as net_gmv,
    sum(localized_merchant_eat_cost_amount) as localized_merchant_eat_cost_amount,
    sum(paid_merchant_usd) as paid_merchant_usd,
    sum(merchant_eat_cost_in_usd) as merchant_eat_cost_in_usd,
    sum(tax_cost) as tax_cost,
    sum(merchant_tax_paid_usd) as merchant_tax_paid_usd,
    sum(merchant_tax_merch_eat_usd) as merchant_tax_merch_eat_usd,
    sum(merchant_tax_merch_eat) as merchant_tax_merch_eat,
    sum(orig_full_cost_no_rebate) as orig_full_cost_no_rebate,
    sum(full_cost_no_rebate) as full_cost_no_rebate,
    sum(price_gmv) as price_gmv,
    sum(shipping_gmv) as shipping_gmv,
    sum(tax_flat_rate_shipping_gmv) as tax_flat_rate_shipping_gmv,
    sum(merchant_price) as merchant_price,
    sum(merchant_shipping) as merchant_shipping,
    sum(ad_spend) as ad_spend,
    sum(ad_spend_gmv) as ad_spend_gmv,
    sum(refund_amount) as refund_amount,
    sum(log_revenue) as log_revenue,
    sum(log_costs) as log_costs,
    sum(pb_revenue) as pb_revenue
from {{ ref('daily_finance_metrics') }}
group by 1, 2, 3, 4, 5
