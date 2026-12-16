{{ config(materialized='view') }}

{#
  Logical Tableau view — Supply Data / Weekly Exec Business Review /
  Custom SQL Query (new_new_merchant_stats).

  Grain matches catalog view.sql: one row per
  (reg_month, merchant_country, state, wss_tier, aov_bucket) with
  pre-aggregated new-merchant registration / order / BBE / WSS stats,
  left-joined to platform monthly GMV / order totals on reg_month.

  Cohort: non-store merchants whose ObjectId-prefix registration epoch
  > 1641024000 (2022-01-01 UTC). Order / BBE history uses the baked
  dt floors from view.sql (>= 2022-01-01 etc.).

  Hive wrapper rename: sweeper.merchant_fine_audit.type → fine_type_code.

  Source catalog:
  semantic_layer/prompts/src/tableau/supply_data/weekly_exec_business_review/new_new_merchant_stats__af3797be_3d16_ac.json
#}

with merchant as (

    select
        a.merchant_id,
        a.merchant_state,
        a.is_active,
        a.merchant_country,
        case
            when a.merchant_state = 1 then 'Pending'
            when a.merchant_state = 2 then 'Approved'
            when a.merchant_state = 3 then 'Disabled'
            when a.merchant_state = 6 then 'Vacation'
            when a.merchant_state = 8 then 'Wish_Express_Only'
            else 'Others'
        end as state,
        a.reg_time,
        b.wss_tier,
        a.onboarding_completed,
        b.is_overwrite,
        case
            when b.wss_tier != 'Unassessed' then b.score
            else null
        end as score
    from {{ ref('wish__dim_all_merchants') }} as a
    left join {{ ref('merchant_quality_score') }} as b
        on a.merchant_id = b.merchant_id
    where cast(from_base(substr(a.merchant_id, 1, 8), 16) as integer) > 1641024000
        and a.is_store_merchant like 'False'

),

bad_reviews as (

    select
        transaction_id,
        variation_id,
        max_by(rating, "time") as rating
    from {{ ref('product_feedback_rating') }}
    where dt >= date '2021-12-21'
        and likely_fake like 'false'
        and cast(rating as integer) <= 2
    group by 1, 2

),

bad_review_oids as (

    select f.m_transaction_id as bad_oid
    from {{ ref('fact_trans_detail') }} as f
    inner join bad_reviews as b
        on f.c_transaction_id = b.transaction_id
        and f.variation_id = b.variation_id
    where f.dt >= '2022-01-01'
        and f.payment_received_time is not null

),

snad_oids as (

    select m_transaction_id as snad_oid
    from {{ ref('fact_trans_detail') }}
    where dt >= '2022-01-01'
        and refund_reason_category in (23, 26, 27)
        and payment_received_time is not null

),

inr_oids as (

    select m_transaction_id as inr_oid
    from {{ ref('fact_trans_detail') }}
    where dt >= '2022-01-01'
        and refund_reason_category in (1, 0, 29, 35, 20, 33)
        and payment_received_time is not null

    union

    select order_id as inr_oid
    from {{ ref('merchant_fine_audit') }}
    where dt >= '2022-01-01'
        and date_trunc(
            'day',
            cast(
                from_unixtime(
                    from_base(substr(order_id, 1, 8), 16),
                    'America/Los_Angeles'
                ) as timestamp
            )
        ) >= cast('2022-01-01' as timestamp)
        and fine_type_code in (25, 24, 19, 20)
        and order_id is not null

),

txn as (

    select
        a.merchant_id,
        sum(a.gmv) as gmv,
        count(distinct a.m_transaction_id) as m_txn,
        1.00 * sum(a.gmv) / count(distinct a.m_transaction_id) as aov
    from {{ ref('fact_trans_detail') }} as a
    where a.order_approved_time is not null
        and (a.is_ltd_product is null or a.is_ltd_product = 'false')
        and a.released_to_merchant_time is not null
        and a.dt >= '2022-01-01'
    group by 1

),

bbe as (

    select
        a.merchant_id,
        case
            when a.m_transaction_id in (select snad_oid from snad_oids) then 'SNAD'
            when a.m_transaction_id in (select inr_oid from inr_oids) then 'INR'
            when a.m_transaction_id in (select bad_oid from bad_review_oids) then 'Bad_review'
            else 'non_bbe'
        end as bad_buyer_category,
        sum(a.gmv) as gmv,
        count(distinct a.m_transaction_id) as m_txn
    from {{ ref('fact_trans_detail') }} as a
    where a.order_approved_time is not null
        and (a.is_ltd_product is null or a.is_ltd_product = 'false')
        and a.released_to_merchant_time is not null
        and a.dt >= '2022-01-01'
    group by 1, 2

),

bbe_pivot_gmv as (

    select
        merchant_id,
        max(case when key = 'SNAD' then value else 0 end) as snad_gmv,
        max(case when key = 'INR' then value else 0 end) as inr_gmv,
        max(case when key = 'Bad_review' then value else 0 end) as bad_review_gmv,
        max(case when key = 'non_bbe' then value else 0 end) as non_bbe_gmv
    from (
        select merchant_id, bad_buyer_category, gmv
        from bbe
    ) as test_data (merchant_id, key, value)
    group by 1

),

bbe_pivot_order as (

    select
        merchant_id,
        max(case when key = 'SNAD' then value else 0 end) as snad_m_txn,
        max(case when key = 'INR' then value else 0 end) as inr_m_txn,
        max(case when key = 'Bad_review' then value else 0 end) as bad_review_m_txn,
        max(case when key = 'non_bbe' then value else 0 end) as non_bbe_m_txn
    from (
        select merchant_id, bad_buyer_category, m_txn
        from bbe
    ) as test_data (merchant_id, key, value)
    group by 1

),

platform_order as (

    select
        cast(
            date_trunc('month', from_unixtime(a.order_time)) as date
        ) as order_month,
        sum(a.gmv) as platform_gmv,
        count(distinct a.m_transaction_id) as platform_m_txn
    from {{ ref('fact_trans_detail') }} as a
    where a.order_approved_time is not null
        and (a.is_ltd_product is null or a.is_ltd_product = 'false')
        and a.released_to_merchant_time is not null
        and a.dt >= '2022-01-01'
        and date_format(from_unixtime(a.order_time), '%Y-%m-%d') >= '2022-01-01'
    group by 1

),

pre_insert as (

    select
        cast(
            date_trunc(
                'month',
                from_unixtime(
                    cast(from_base(substr(a.merchant_id, 1, 8), 16) as integer)
                )
            ) as date
        ) as reg_month,
        a.merchant_country,
        a.state,
        a.wss_tier,
        case
            when b.aov is null then 'No Sale'
            when b.aov <= 10 then '0-10'
            when b.aov <= 20 then '10-20'
            when b.aov <= 50 then '20-50'
            else '50+'
        end as aov_bucket,
        count(distinct a.merchant_id) as reg_merchant_count,
        count(
            distinct case
                when a.onboarding_completed = 'True' then a.merchant_id
                else null
            end
        ) as onboarded_merchant_count,
        count(
            distinct case
                when a.wss_tier != 'Unassessed' then a.merchant_id
                else null
            end
        ) as wss_merchant_count,
        count(
            distinct case
                when a.is_overwrite = 1 then a.merchant_id
                else null
            end
        ) as overwrite_merchant_count,
        count(distinct b.merchant_id) as merchant_with_order_count,
        sum(b.gmv) as gmv,
        sum(b.m_txn) as m_txn,
        sum(c.snad_gmv) as snad_gmv,
        sum(c.inr_gmv) as inr_gmv,
        sum(c.bad_review_gmv) as bad_review_gmv,
        sum(c.non_bbe_gmv) as non_bbe_gmv,
        sum(d.snad_m_txn) as snad_m_txn,
        sum(d.inr_m_txn) as inr_m_txn,
        sum(d.bad_review_m_txn) as bad_review_m_txn,
        sum(d.non_bbe_m_txn) as non_bbe_m_txn,
        avg(a.score) as avg_score,
        sum(a.score) as sum_score
    from merchant as a
    left join txn as b
        on a.merchant_id = b.merchant_id
    left join bbe_pivot_gmv as c
        on a.merchant_id = c.merchant_id
    left join bbe_pivot_order as d
        on a.merchant_id = d.merchant_id
    group by 1, 2, 3, 4, 5

)

select
    a.reg_month,
    a.merchant_country,
    a.state,
    a.wss_tier,
    a.aov_bucket,
    a.reg_merchant_count,
    a.onboarded_merchant_count,
    a.wss_merchant_count,
    a.overwrite_merchant_count,
    a.merchant_with_order_count,
    a.gmv,
    a.m_txn,
    a.snad_gmv,
    a.inr_gmv,
    a.bad_review_gmv,
    a.non_bbe_gmv,
    a.snad_m_txn,
    a.inr_m_txn,
    a.bad_review_m_txn,
    a.non_bbe_m_txn,
    a.avg_score,
    a.sum_score,
    b.platform_gmv,
    b.platform_m_txn
from pre_insert as a
left join platform_order as b
    on a.reg_month = b.order_month
