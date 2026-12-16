{{ config(materialized='view') }}

{#
  Logical Tableau view — Ops Analytics / NPS / Fact Trans.

  Implements catalog view.sql over Hive refs:
    wish.fact_trans_detail
    sweeper.wish_experience_survey

  Grain: one row per commerce line item × survey event after INNER JOIN
  on survey.transaction_id = fact.c_transaction_id with nps_score IS NOT
  NULL. Fan-out is expected (many lines per transaction; many survey
  events per transaction) — prefer count_distinct metrics for NPS.

  view.sql SELECT omitted survey payload columns that fields[] bind to
  (nps_score, answers, transaction_id, promote/neutral/detract, areas,
  Date). Those are projected from the joined survey ref and derived here
  (see YAML parity_notes).

  Extract window from view.sql left as query-time filter:
    cast(from_unixtime(transaction_time) as date)
      between date_add('day', -720, current_date) and current_date

  Source catalog:
  semantic_layer/prompts/src/tableau/ops_analytics/nps/nps_historical__561361e8_a460_89.json
#}

select
    -- surrogate primary key (line × survey event)
    concat(
        coalesce(a.transaction_variation_id, ''),
        '|',
        coalesce(b.survey_event_id, '')
    ) as nps_historical_row_id,

    a.transaction_variation_id,
    b.survey_event_id,

    -- view.sql fact columns
    a.c_transaction_id,
    a.user_id,
    cast(
        from_unixtime(
            from_base(substr(a.user_id, 1, 8), 16),
            'America/Los_Angeles'
        ) as date
    ) as uid_reg_date,
    a.state,
    a.refund_reason_category,
    a.product_id,
    a.shipping_country,
    a.shipping_state,
    a.shipping_city,
    a.wish_fulfill_warehouse_id,
    a.is_strategic_merchant,
    a.country_code,
    a.min_shipping_time_shown,
    a.max_shipping_time_shown,
    a.merchant_id,
    a.merchant_payment_status,
    a.declined_reason,
    a.merchant_warehouse_id,
    cast(from_unixtime(a.user_confirmed_delivery) as date)
        as user_confirmed_delivery,
    a.shipping_option_id,
    a.delivered,
    cast(from_unixtime(a.marked_shipped) as date) as marked_shipped_date,
    cast(from_unixtime(a.confirmed_shipped) as date)
        as confirmed_shipped_date,
    a.origin_country,
    a.is_delivered,
    a.shipping_country_tracking,
    a.provider_id,
    a.is_wish_express,
    -- Hive wrapper renames physical `total` → total_amount
    a.total_amount as total,
    cast(from_unixtime(a.released_to_merchant_time) as date)
        as released_to_merchant_date,
    cast(from_unixtime(a.delivered) as date) as delivered_date,
    cast(from_unixtime(a.transaction_time) as date) as transaction_date,
    cast(from_unixtime(a.confirmed_delivered_time) as date)
        as confirmed_delivered_date,
    cast(from_unixtime(a.exp_delivery_time) as date) as exp_delivery_date,
    cast(from_unixtime(b.time) as date) as nps_date,
    cast(
        from_unixtime(
            try_cast(a.wish_express_delivery_deadline as integer)
        ) as date
    ) as wish_express_delivery_deadline,
    a.m_transaction_id,
    a.paid_shipping,
    a.total_shipping,
    a.paid_price,
    a.gmv,
    a.refund_amount,
    a.quantity,
    a.qty_refunded,

    -- survey columns required by fields[] (omitted from view.sql SELECT)
    b.transaction_id,
    b.nps_score,
    b.answers,
    case
        when b.answers like '%Item%' then 'Product quality'
        when b.answers like '%Product quality%' then 'Product quality'
        when b.answers like '%Money%' then 'Product price'
        when b.answers like '%Payment%' then 'Payment and Checkout'
        when b.answers like '%Shipping%' then 'Shipping or Delivery'
        when b.answers like '%Shopping%' then 'Shopping Experience'
        when b.answers like '%price%' then 'Product price'
        when b.answers like '%Product price%' then 'Product price'
        when b.answers like '%quality%' then 'Product quality'
        when b.answers like '%Customer service%' then 'Customer Service'
        when b.answers like '%In-app shopping experience%'
            then 'In-app shopping experience'
        else 'Other'
    end as areas,
    case
        when try_cast(b.nps_score as integer) >= 9 then 1
        else 0
    end as promote,
    case
        when try_cast(b.nps_score as integer) < 9
            and try_cast(b.nps_score as integer) > 6 then 1
        else 0
    end as neutral,
    case
        when try_cast(b.nps_score as integer) <= 6 then 1
        else 0
    end as detract,

    -- stable calculated dimensions from fields[]
    year(cast(from_unixtime(b.time) as date)) as cal_year,
    year(cast(from_unixtime(a.transaction_time) as date))
        as cal_year_transaction,
    date_add(
        'day',
        cast(a.max_shipping_time_shown as integer),
        cast(from_unixtime(a.released_to_merchant_time) as date)
    ) as calendar_edd,
    case
        when a.total_amount < 10 then 'Less Than $10'
        when a.total_amount < 20 then '$11 - $20'
        when a.total_amount < 30 then '$21 - $30'
        when a.total_amount < 40 then '$31 - $40'
        when a.total_amount < 50 then '$41 - $50'
        when a.total_amount < 60 then '$51 - $60'
        when a.total_amount < 70 then '$61 - $70'
        when a.total_amount < 80 then '$71 - $80'
        when a.total_amount < 90 then '$81 - $90'
        when a.total_amount < 100 then '$91 - $100'
        else 'Over $100'
    end as cart_price_tier,
    case
        when a.paid_price < 10 then 'Less Than $10'
        when a.paid_price < 20 then '$11 - $20'
        when a.paid_price < 30 then '$21 - $30'
        when a.paid_price < 40 then '$31 - $40'
        when a.paid_price < 50 then '$41 - $50'
        when a.paid_price < 60 then '$51 - $60'
        when a.paid_price < 70 then '$61 - $70'
        when a.paid_price < 80 then '$71 - $80'
        when a.paid_price < 90 then '$81 - $90'
        when a.paid_price < 100 then '$91 - $100'
        else 'Over $100'
    end as paid_item_price_tier,
    case
        when a.total_shipping < 10 then 'Less Than $10'
        when a.total_shipping < 20 then '$11 - $20'
        when a.total_shipping < 30 then '$21 - $30'
        when a.total_shipping < 40 then '$31 - $40'
        when a.total_shipping < 50 then '$41 - $50'
        when a.total_shipping < 60 then '$51 - $60'
        when a.total_shipping < 70 then '$61 - $70'
        when a.total_shipping < 80 then '$71 - $80'
        when a.total_shipping < 90 then '$81 - $90'
        when a.total_shipping < 100 then '$91 - $100'
        else 'Over $100'
    end as shipping_price_tier,
    case
        when a.shipping_country in (
            'US', 'CA', 'IT', 'GB', 'DE', 'FR', 'MX', 'AU', 'BR'
        ) then a.shipping_country
        else 'ROW'
    end as key_countries,
    case
        when a.shipping_country in (
            'US', 'CA', 'IT', 'GB', 'DE', 'FR', 'MX', 'AU', 'BR',
            'SZ', 'SE', 'NO'
        ) then a.shipping_country
        else 'Global'
    end as top_countries,
    case
        when a.shipping_country in (
            'BW', 'CM', 'DZ', 'EG', 'GA', 'GH', 'KE', 'MA', 'MG', 'MU', 'MZ',
            'NA', 'NG', 'RE', 'SC', 'SH', 'SN', 'SZ', 'TN', 'UG', 'ZA', 'ZM',
            'ZW'
        ) then 'Africa'
        when a.shipping_country in (
            'AE', 'AF', 'AM', 'BD', 'BH', 'BT', 'HK', 'ID', 'IL', 'IN', 'JO',
            'JP', 'KG', 'KH', 'KR', 'KW', 'LA', 'LB', 'LK', 'MM', 'MN', 'MV',
            'MY', 'NP', 'OM', 'PH', 'PK', 'QA', 'SA', 'SG', 'TH', 'TW', 'UZ',
            'VN'
        ) then 'Asia'
        when a.shipping_country = 'CN' then 'China'
        when a.shipping_country in (
            'AD', 'AL', 'AT', 'AZ', 'BA', 'CH', 'GE', 'GG', 'GI', 'IS', 'JE',
            'KZ', 'LI', 'MC', 'MD', 'ME', 'MK', 'NO', 'RS', 'RU', 'SM', 'TR',
            'UA'
        ) then 'Europe Non EU'
        when a.shipping_country in (
            'BE', 'BG', 'CY', 'CZ', 'DE', 'DK', 'EE', 'ES', 'FI', 'FR', 'GB',
            'GR', 'HR', 'HU', 'IE', 'IT', 'LT', 'LU', 'LV', 'MT', 'NL', 'PL',
            'PT', 'RO', 'SE', 'SI', 'SK'
        ) then 'EU'
        when a.shipping_country in (
            'AG', 'AI', 'AW', 'BB', 'BM', 'BS', 'BZ', 'CA', 'CR', 'DM', 'DO',
            'GD', 'GP', 'GT', 'HN', 'JM', 'KY', 'LC', 'MS', 'MX', 'NI', 'PA',
            'PR', 'SV', 'SX', 'TT', 'VG', 'VI'
        ) then 'North America'
        when a.shipping_country = 'US' then 'United States'
        when a.shipping_country = 'AU' then 'Australia'
        when a.shipping_country in (
            'FJ', 'GU', 'NC', 'NU', 'NZ', 'SB', 'TO', 'TV', 'VU'
        ) then 'Oceania'
        when a.shipping_country in (
            'AR', 'BO', 'BR', 'CL', 'CO', 'EC', 'GY', 'PE', 'PY', 'SR', 'UY',
            'VE'
        ) then 'South America'
        else a.shipping_country
    end as destination_region,
    case
        when a.origin_country is null then 'China'
        when a.origin_country in (
            'BW', 'CM', 'DZ', 'EG', 'GA', 'GH', 'KE', 'MA', 'MG', 'MU', 'MZ',
            'NA', 'NG', 'RE', 'SC', 'SH', 'SN', 'SZ', 'TN', 'UG', 'ZA', 'ZM',
            'ZW'
        ) then 'Africa'
        when a.origin_country in (
            'AE', 'AF', 'AM', 'BD', 'BH', 'BT', 'HK', 'ID', 'IL', 'IN', 'JO',
            'JP', 'KG', 'KH', 'KR', 'KW', 'LA', 'LB', 'LK', 'MM', 'MN', 'MV',
            'MY', 'NP', 'OM', 'PH', 'PK', 'QA', 'SA', 'SG', 'TH', 'TW', 'UZ',
            'VN'
        ) then 'Asia'
        when a.origin_country = 'CN' then 'China'
        when a.origin_country in (
            'AD', 'AL', 'AT', 'AZ', 'BA', 'CH', 'GE', 'GG', 'GI', 'IS', 'JE',
            'KZ', 'LI', 'MC', 'MD', 'ME', 'MK', 'NO', 'RS', 'RU', 'SM', 'TR',
            'UA'
        ) then 'Europe Non EU'
        when a.origin_country in (
            'BE', 'BG', 'CY', 'CZ', 'DE', 'DK', 'EE', 'ES', 'FI', 'FR', 'GB',
            'GR', 'HR', 'HU', 'IE', 'IT', 'LT', 'LU', 'LV', 'MT', 'NL', 'PL',
            'PT', 'RO', 'SE', 'SI', 'SK'
        ) then 'EU'
        when a.origin_country in (
            'AG', 'AI', 'AW', 'BB', 'BM', 'BS', 'BZ', 'CA', 'CR', 'DM', 'DO',
            'GD', 'GP', 'GT', 'HN', 'JM', 'KY', 'LC', 'MS', 'MX', 'NI', 'PA',
            'PR', 'SV', 'SX', 'TT', 'VG', 'VI'
        ) then 'North America'
        when a.origin_country = 'US' then 'United States'
        when a.origin_country = 'AU' then 'Australia'
        when a.origin_country in (
            'FJ', 'GU', 'NC', 'NU', 'NZ', 'SB', 'TO', 'TV', 'VU'
        ) then 'Oceania'
        when a.origin_country in (
            'AR', 'BO', 'BR', 'CL', 'CO', 'EC', 'GY', 'PE', 'PY', 'SR', 'UY',
            'VE'
        ) then 'South America'
        else a.origin_country
    end as origin_region,
    case
        when cast(from_unixtime(a.transaction_time) as varchar) = '2021-01-01'
            then 'New Years 2021'
        when cast(from_unixtime(a.transaction_time) as varchar) = '2022-01-01'
            then 'New Years 2022'
        when cast(from_unixtime(a.transaction_time) as varchar) = '2021-11-25'
            then 'Thanksgiving 2021'
        when cast(from_unixtime(a.transaction_time) as varchar) = '2021-11-26'
            then 'Black Friday 2021'
        when cast(from_unixtime(a.transaction_time) as varchar) = '2021-11-24'
            then 'Day Before Thanksgiving 2021'
        when cast(from_unixtime(a.transaction_time) as varchar) = '2021-11-29'
            then 'Cyber Monday 2021'
        when cast(from_unixtime(a.transaction_time) as varchar) = '2021-11-11'
            then 'Singles Day 2021'
        when cast(from_unixtime(a.transaction_time) as varchar) = '2021-12-24'
            then 'Chistmas Eve 2021'
        when cast(from_unixtime(a.transaction_time) as varchar) = '2021-12-25'
            then 'Christmas 2021'
        else 'Other'
    end as key_sales_dates,
    coalesce(
        cast(from_unixtime(a.user_confirmed_delivery) as date),
        cast(from_unixtime(a.delivered) as date)
    ) as delivery_date,
    case
        when cast(
            from_unixtime(
                try_cast(a.wish_express_delivery_deadline as integer)
            ) as date
        ) < date_add(
            'day',
            cast(a.max_shipping_time_shown as integer),
            cast(from_unixtime(a.released_to_merchant_time) as date)
        )
            then cast(
                from_unixtime(
                    try_cast(a.wish_express_delivery_deadline as integer)
                ) as date
            )
        else date_add(
            'day',
            cast(a.max_shipping_time_shown as integer),
            cast(from_unixtime(a.released_to_merchant_time) as date)
        )
    end as expected_delivery_date,
    -- bound_formula uses delivered_Date (not Delivery Date)
    date_diff(
        'day',
        case
            when cast(
                from_unixtime(
                    try_cast(a.wish_express_delivery_deadline as integer)
                ) as date
            ) < date_add(
                'day',
                cast(a.max_shipping_time_shown as integer),
                cast(from_unixtime(a.released_to_merchant_time) as date)
            )
                then cast(
                    from_unixtime(
                        try_cast(a.wish_express_delivery_deadline as integer)
                    ) as date
                )
            else date_add(
                'day',
                cast(a.max_shipping_time_shown as integer),
                cast(from_unixtime(a.released_to_merchant_time) as date)
            )
        end,
        cast(from_unixtime(a.delivered) as date)
    ) as days_over_edd,
    -- bound_formula TTD uses delivered_Date
    abs(
        date_diff(
            'day',
            cast(from_unixtime(a.released_to_merchant_time) as date),
            cast(from_unixtime(a.delivered) as date)
        )
    ) as ttd,
    case
        when try_cast(b.nps_score as integer) > 8 then 'Promoter'
        when try_cast(b.nps_score as integer) < 7 then 'Detractor'
        else 'Passive'
    end as nps_breakout,
    case
        when cast(from_unixtime(b.time) as varchar) in (
            '2022-01-30', '2022-01-31', '2022-02-01', '2022-02-02',
            '2022-02-03', '2022-02-04', '2022-02-05'
        ) then 'Error week'
        else 'Non Error Week'
    end as nps_error_flag,
    case
        when cast(from_unixtime(a.transaction_time) as varchar) between
            '2022-01-16' and '2022-02-05'
            then 'Error week'
        else 'Non Error Week'
    end as nps_error_flag_transaction,
    case
        when b.answers is null then 'Null'
        else 'Answer'
    end as null_answers_flag,
    case
        when cast(a.state as varchar) = '0' then 'Pending'
        when cast(a.state as varchar) = '1' then 'Approved'
        when cast(a.state as varchar) = '3' then 'Shipped'
        when cast(a.state as varchar) = '4' then 'Declined / Fraud'
        when cast(a.state as varchar) = '5' then 'Refunded'
        when cast(a.state as varchar) = '10' then 'Pending Payment'
        when cast(a.state as varchar) = '12' then 'Required Review'
        else cast(a.state as varchar)
    end as state_reasons,
    case
        when a.is_wish_express is null then 'false'
        else cast(a.is_wish_express as varchar)
    end as wish_express,
    case
        when a.provider_id = 235 then 'wishpost'
        else 'nonwishpost'
    end as wishpost_flag,
    date_format(cast(from_unixtime(b.time) as date), '%M')
        as survey_month_name,
    cast(month(cast(from_unixtime(b.time) as date)) as integer)
        as survey_month_num,
    year(cast(from_unixtime(b.time) as date)) as survey_year,
    cast(from_unixtime(b.time) as varchar) as survey_date_str,
    cast(from_unixtime(a.transaction_time) as varchar)
        as transaction_date_str,
    cast(month(cast(from_unixtime(a.transaction_time) as date)) as varchar)
        as transaction_date_month,
    cast(year(cast(from_unixtime(a.transaction_time) as date)) as varchar)
        as transaction_date_year,
    date_format(
        cast(from_unixtime(a.transaction_time) as date), '%M'
    ) as month_transaction_name,
    case
        when month(cast(from_unixtime(b.time) as date)) < 7 then 'H1'
        else 'H2'
    end as year_half,
    concat(
        cast(year(cast(from_unixtime(b.time) as date)) as varchar),
        ' ',
        case
            when month(cast(from_unixtime(b.time) as date)) < 7 then 'H1'
            else 'H2'
        end
    ) as year_half_label

from {{ ref('fact_trans_detail') }} as a
inner join {{ ref('wish_experience_survey') }} as b
    on b.transaction_id = a.c_transaction_id
where a.dt >= date '2021-01-01'
    and b.nps_score is not null
