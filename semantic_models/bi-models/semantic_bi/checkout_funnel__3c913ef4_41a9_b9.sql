{{ config(materialized='view') }}

{#
  Tableau logical view: Merchant Risk / Consumer Funnel / Custom SQL Query
  (checkout funnel × cart-split experiment assignments).

  Grain: one row per
    (dt, if_exp, bucket, experimentation_name, lifecycle, exp_country,
     experiment_starting_date, experiment_ending_date, experiment_status,
     exp_client, cart_type, country_code, client)
  with pre-aggregated distinct-user funnel counts and sum(gmv).

  Hive column maps:
    assignments.id → subject_id (aliased user_id)
    assignments.experimentation_bucket → bucket
    requests._country_code / _client → country_code / client
      (MetricFlow forbids leading-underscore semantic names)

  Business filters kept in the view:
    - experimentation_name IN (ios/android cart_split country variants)
    - buyers: (is_ltd_product IS NULL OR is_ltd_product = 'false')
    - requests: _tid IN (funnel handler set) and _client IN (androidapp, iosapp, msite)

  Tableau extract window dt >= '2023-01-01' on assignments / requests /
  fact_trans_detail is left as a query-time filter.

  Catalog:
  semantic_layer/prompts/src/tableau/merchant_risk/consumer_funnel/checkout_funnel__3c913ef4_41a9_b9.json
#}

with experiment_window as (
    select
        a.experimentation_name,
        min(a.dt) as mindt,
        max(a.dt) as maxdt,
        case
            when cast(max(a.dt) as date) >= date_add('day', -3, current_date)
                then 'ongoing'
            else 'stopped'
        end as exp_status
    from {{ ref('assignments') }} as a
    where a.experimentation_name in (
        'ios_cart_split_ca',
        'android_cart_split_us',
        'android_cart_split_phase_2',
        'android_cart_split_ca',
        'ios_cart_split_phase_2',
        'ios_cart_split_it',
        'ios_cart_split_es',
        'ios_cart_split_us',
        'android_cart_split_it',
        'android_cart_split_es',
        'android_cart_split_au',
        'ios_cart_split_au'
    )
    group by 1
),

exp as (
    select distinct
        b.dt,
        b.subject_id as user_id,
        b.experimentation_bucket as bucket,
        w.experimentation_name,
        case
            when w.experimentation_name in (
                'ios_cart_split_ca', 'android_cart_split_ca'
            ) then 'CA'
            when w.experimentation_name in (
                'android_cart_split_us', 'ios_cart_split_us'
            ) then 'US'
            when w.experimentation_name in (
                'android_cart_split_phase_2', 'ios_cart_split_phase_2'
            ) then 'Multiple Others'
            when w.experimentation_name in (
                'ios_cart_split_it', 'android_cart_split_it'
            ) then 'IT'
            when w.experimentation_name in (
                'ios_cart_split_es', 'android_cart_split_es'
            ) then 'ES'
            when w.experimentation_name in (
                'android_cart_split_au', 'ios_cart_split_au'
            ) then 'AU'
        end as exp_country,
        w.mindt,
        w.maxdt,
        w.exp_status,
        case
            when w.experimentation_name in (
                'ios_cart_split_ca',
                'ios_cart_split_us',
                'ios_cart_split_it',
                'ios_cart_split_es',
                'ios_cart_split_au',
                'ios_cart_split_phase_2'
            ) then 'iosapp'
            when w.experimentation_name in (
                'android_cart_split_us',
                'android_cart_split_phase_2',
                'android_cart_split_it',
                'android_cart_split_es',
                'android_cart_split_au',
                'android_cart_split_ca'
            ) then 'androidapp'
        end as exp_client
    from experiment_window as w
    inner join {{ ref('assignments') }} as b
        on w.experimentation_name = b.experimentation_name
    where b.experimentation_name in (
        'ios_cart_split_ca',
        'android_cart_split_us',
        'android_cart_split_phase_2',
        'android_cart_split_ca',
        'ios_cart_split_phase_2',
        'ios_cart_split_it',
        'ios_cart_split_es',
        'ios_cart_split_us',
        'android_cart_split_it',
        'android_cart_split_es',
        'android_cart_split_au',
        'ios_cart_split_au'
    )
),

buyers as (
    select
        t.dt,
        t.user_id,
        sum(t.gmv) as gmv,
        count(distinct t.c_transaction_id) as incoming_txns,
        count(
            distinct case
                when t.payment_received_time is not null
                    then t.c_transaction_id
            end
        ) as approved_txns
    from {{ ref('fact_trans_detail') }} as t
    where (t.is_ltd_product is null or t.is_ltd_product = 'false')
    group by 1, 2
),

funnel_requests as (
    select distinct
        r._uid,
        r._tid,
        r.dt,
        r._country_code,
        r._client
    from {{ ref('sweeper_pt__requests') }} as r
    where r._tid in (
        89, 33918, 1423, 41460, 41461, 41462,
        76, 30759, 30765, 357, 1424, 1425, 33919
    )
      and r._client in ('androidapp', 'iosapp', 'msite')
),

base as (
    select
        ft.dt,
        case when c.bucket is null then 'n' else 'y' end as if_exp,
        c.bucket,
        c.experimentation_name,
        j.lifecycle,
        c.exp_country,
        c.mindt as experiment_starting_date,
        case
            when c.exp_status = 'ongoing' then null
            else c.maxdt
        end as experiment_ending_date,
        c.exp_status as experiment_status,
        c.exp_client,
        case
            when ft._client in ('androidapp', 'iosapp')
                and ft._country_code in ('US', 'AU')
                then 'new'
            when c.bucket = 'control' then 'old'
            when c.bucket = 'show' then 'new'
            else 'unknown'
        end as cart_type,
        case
            when ft._country_code in ('US', 'CA', 'AU', 'IT', 'ES', 'GB')
                then ft._country_code
            else 'ROW'
        end as country_code,
        ft._client as client,
        sum(d.gmv) as gmv,
        count(
            distinct case when ft._tid in (89, 33918) then ft._uid end
        ) as cart_imp,
        count(
            distinct case
                when ft._tid in (1423, 41460, 41461, 41462) then ft._uid
            end
        ) as cart_checkout_click,
        count(
            distinct case when ft._tid in (41462) then ft._uid end
        ) as new_cart_rtb_checkout_click,
        count(
            distinct case when ft._tid in (41460) then ft._uid end
        ) as new_cart_non_rtb_checkout_no_ship_no_bill_click,
        count(
            distinct case when ft._tid in (41461) then ft._uid end
        ) as new_cart_non_rtb_checkout_no_bill_click,
        count(
            distinct case when ft._tid in (33919) then ft._uid end
        ) as review_order_page_imp,
        count(
            distinct case when ft._tid in (41463) then ft._uid end
        ) as review_order_page_cart_click,
        count(
            distinct case
                when ft._tid in (1423, 1424, 1425) then ft._uid
            end
        ) as place_order_click,
        count(
            distinct case
                when ft._tid in (30759, 30765, 357, 76) then ft._uid
            end
        ) as order_confirmation_imp,
        count(
            distinct case
                when d.incoming_txns > 0
                    and ft._tid in (30759, 30765, 357, 76)
                    then ft._uid
            end
        ) as incoming_buyers,
        count(
            distinct case
                when d.approved_txns > 0
                    and ft._tid in (30759, 30765, 357, 76)
                    then ft._uid
            end
        ) as approved_buyers
    from funnel_requests as ft
    left join exp as c
        on c.dt = ft.dt
        and ft._uid = c.user_id
        and c.exp_client = ft._client
    left join buyers as d
        on d.dt = ft.dt
        and ft._uid = d.user_id
    left join {{ ref('ulc_active_user_stages_daily') }} as j
        on j.user_id = ft._uid
        and j.dt = ft.dt
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13
)

select
    b.dt,
    b.if_exp,
    b.bucket,
    b.experimentation_name,
    b.lifecycle,
    b.exp_country,
    b.experiment_starting_date,
    b.experiment_ending_date,
    b.experiment_status,
    b.exp_client,
    b.cart_type,
    b.country_code,
    b.client,
    cast(date_trunc('week', b.dt) as date) as week_start,
    case
        when b.country_code = b.exp_country then 'y'
        else 'n'
    end as if_country_correct,
    case
        when b.dt > cast(b.experiment_starting_date as date)
            and (
                b.experiment_ending_date is null
                or b.dt < cast(b.experiment_ending_date as date)
            )
            then 'y'
        else 'n'
    end as if_during_experiment_period,
    case
        when b.if_exp = 'y' and b.country_code <> b.exp_country then 'n'
        else 'y'
    end as should_include,
    case
        when b.experiment_ending_date is null then 'present'
        else cast(b.experiment_ending_date as varchar)
    end as experiment_ending_date_display,
    b.gmv,
    b.cart_imp,
    b.cart_checkout_click,
    b.new_cart_rtb_checkout_click,
    b.new_cart_non_rtb_checkout_no_ship_no_bill_click,
    b.new_cart_non_rtb_checkout_no_bill_click,
    b.review_order_page_imp,
    b.review_order_page_cart_click,
    b.place_order_click,
    b.order_confirmation_imp,
    b.incoming_buyers,
    b.approved_buyers
from base as b
