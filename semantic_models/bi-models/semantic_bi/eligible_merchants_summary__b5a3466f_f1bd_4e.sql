{{ config(materialized='view') }}

{#
  Logical Tableau view — Supply Data / MFP Tracking Dashboard / Custom SQL Query
  (eligible_merchants_summary).

  Implements catalog view.sql over Hive refs:
    (1) Eligible merchants: distinct merchant_id from merchant_quality_score
        with wss_tier in Platinum / Gold / Silver,
    (2) Merchant display_name / bd_rep from wish.dim_all_merchants,
    (3) Per-merchant MFP campaign counts (latest log state via MAX_BY on
        log_time_sec, then COUNT DISTINCT campaign_id by state / promotion),
    (4) Latest WSS tier / MQS score from merchant_quality_score (unfiltered
        datestr join — same as Custom SQL; may fan out on datestr).

  Hive wrapper column maps (mfp_campaign_log): name→campaign_name,
  time→log_time_sec, start_time/end_time→start_time_ts/end_time_ts,
  approved_time→approved_time_sec. mqs_datestr (t4.datestr) is added for
  MetricFlow agg_time_dimension; not in catalog view.sql SELECT.

  Source catalog:
  semantic_layer/prompts/src/tableau/supply_data/mfp_tracking_dashboard/eligible_merchants_summary__b5a3466f_f1bd_4e.json
#}

with eligible_merchants as (

    select distinct
        a.merchant_id
    from {{ ref('merchant_quality_score') }} as a
    where a.wss_tier in ('Platinum', 'Gold', 'Silver')

),

merchant_details as (

    select
        em.merchant_id,
        dm.display_name,
        dm.bd_rep
    from eligible_merchants as em
    left join {{ ref('wish__dim_all_merchants') }} as dm
        on em.merchant_id = dm.merchant_id

),

campaign_latest as (

    select
        x3.campaign_id,
        max_by(x3.campaign_name, x3.log_time_sec) as name,
        max_by(x3.promotion_type_string, x3.log_time_sec) as promotion_type_string,
        max_by(x3.merchant_id, x3.log_time_sec) as merchant_id,
        max_by(x3.approved_time_sec, x3.log_time_sec) as approved_time,
        max_by(x3.state, x3.log_time_sec) as state,
        max_by(x3.start_time_ts, x3.log_time_sec) as start_time,
        max_by(x3.end_time_ts, x3.log_time_sec) as end_time,
        max_by(x3.cancel_by, x3.log_time_sec) as cancel_by,
        max_by(x3.action, x3.log_time_sec) as action,
        max_by(x3.state_string, x3.log_time_sec) as state_string,
        max_by(x3.variations_discount_data, x3.log_time_sec) as variations_discount_data,
        max_by(x3.source_string, x3.log_time_sec) as source_string,
        max_by(x3.countries, x3.log_time_sec) as countries_list,
        max_by(x3.promotion_type, x3.log_time_sec) as promotion_type
    from {{ ref('mfp_campaign_log') }} as x3
    inner join eligible_merchants as x4
        on x3.merchant_id = x4.merchant_id
    group by x3.campaign_id

),

campaign_counts as (

    select
        merchant_id,
        count(distinct campaign_id) as total_campaigns_created,
        count(distinct case when state = 1 then campaign_id end) as total_campaigns_pending,
        count(distinct case
            when state = 3 and action != 'cancel' then campaign_id
        end) as total_campaigns_scheduled,
        count(distinct case
            when state = 2 and action = 'cancel' and cancel_by = 1 then campaign_id
        end) as total_campaigns_rejected,
        count(distinct case
            when state = 2 and action = 'cancel' and cancel_by = 2 then campaign_id
        end) as total_campaigns_cancelled,
        count(distinct case when promotion_type = 1 then campaign_id end)
            as total_campaigns_created_discount,
        count(distinct case
            when state = 1 and promotion_type = 1 then campaign_id
        end) as total_campaigns_pending_discount,
        count(distinct case
            when state = 3 and promotion_type = 1 and action != 'cancel' then campaign_id
        end) as total_campaigns_scheduled_discount,
        count(distinct case
            when state = 2 and promotion_type = 1 and action = 'cancel' and cancel_by = 1
            then campaign_id
        end) as total_campaigns_rejected_discount,
        count(distinct case
            when state = 2 and promotion_type = 1 and action = 'cancel' and cancel_by = 2
            then campaign_id
        end) as total_campaigns_cancelled_discount,
        count(distinct case when promotion_type = 2 then campaign_id end)
            as total_campaigns_created_flash_sale,
        count(distinct case
            when state = 1 and promotion_type = 2 then campaign_id
        end) as total_campaigns_pending_flash_sale,
        count(distinct case
            when state = 3 and promotion_type = 2 and action != 'cancel' then campaign_id
        end) as total_campaigns_scheduled_flash_sale,
        count(distinct case
            when state = 2 and promotion_type = 2 and action = 'cancel' and cancel_by = 1
            then campaign_id
        end) as total_campaigns_rejected_flash_sale,
        count(distinct case
            when state = 2 and promotion_type = 2 and action = 'cancel' and cancel_by = 2
            then campaign_id
        end) as total_campaigns_cancelled_flash_sale
    from campaign_latest
    group by merchant_id

)

select
    t1.merchant_id,
    t4.datestr as mqs_datestr,
    t4.wss_tier as latest_wss_tier,
    t4.score as latest_mqs_score,
    t1.display_name,
    t1.bd_rep,
    coalesce(t3.total_campaigns_created, 0) as total_campaigns_created,
    coalesce(t3.total_campaigns_pending, 0) as total_campaigns_pending,
    coalesce(t3.total_campaigns_scheduled, 0) as total_campaigns_scheduled,
    coalesce(t3.total_campaigns_rejected, 0) as total_campaigns_rejected,
    coalesce(t3.total_campaigns_cancelled, 0) as total_campaigns_cancelled,
    coalesce(t3.total_campaigns_created_discount, 0) as total_campaigns_created_discount,
    coalesce(t3.total_campaigns_pending_discount, 0) as total_campaigns_pending_discount,
    coalesce(t3.total_campaigns_scheduled_discount, 0) as total_campaigns_scheduled_discount,
    coalesce(t3.total_campaigns_rejected_discount, 0) as total_campaigns_rejected_discount,
    coalesce(t3.total_campaigns_cancelled_discount, 0) as total_campaigns_cancelled_discount,
    coalesce(t3.total_campaigns_created_flash_sale, 0) as total_campaigns_created_flash_sale,
    coalesce(t3.total_campaigns_pending_flash_sale, 0) as total_campaigns_pending_flash_sale,
    coalesce(t3.total_campaigns_scheduled_flash_sale, 0) as total_campaigns_scheduled_flash_sale,
    coalesce(t3.total_campaigns_rejected_flash_sale, 0) as total_campaigns_rejected_flash_sale,
    coalesce(t3.total_campaigns_cancelled_flash_sale, 0) as total_campaigns_cancelled_flash_sale
from merchant_details as t1
left join campaign_counts as t3
    on t1.merchant_id = t3.merchant_id
left join {{ ref('merchant_quality_score') }} as t4
    on t1.merchant_id = t4.merchant_id
