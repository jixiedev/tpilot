{{ config(materialized='view') }}

{#
  Logical Tableau view — Risk & Payments / Accenture MTR Review Dashboard /
  Custom SQL Query.
  Catalog view.sql is select * from risk_datamart.agg_accenture_mtr_review.
  This model lists those columns explicitly over {{ ref('agg_accenture_mtr_review') }}
  and keeps the Hive surrogate mtr_action_event_id for MetricFlow grain.

  Grain: one row per MTR action event (non-CLAIM), same as the Hive wrapper.
  No joins, filters, or date windows in view.sql.

  Source catalog:
  semantic_layer/prompts/src/tableau/risk_payments/accenture_mtr_review_dashboard/agg_accenture_mtr_review_risk_agg_accenture_mtr_review_risk__a05be865_753d_bf.json
#}

select
    mtr.mtr_action_event_id,

    mtr.job_id,
    mtr.uid,
    mtr.transaction_ids,
    mtr.batch_id,

    mtr.action,
    mtr.queue,
    mtr.mtr_state,
    mtr.result,
    mtr.reasons,
    mtr.job_type,
    mtr.review_decision,
    mtr.batch_name,

    mtr.billing_country,
    mtr.shipping_country,
    mtr.merchant_account_display,
    mtr.txn_state,
    mtr.block_reason,
    mtr.user_notes,
    mtr.review_reason_notes,
    mtr.external_claiming_user_name,
    mtr.cb_flag,

    mtr.paid_total,
    mtr.orders_in_txn,
    mtr.quantity_in_txn,
    mtr.external_team_latency,
    mtr.external_team_review_latency,

    mtr.dt,
    mtr.transaction_time,

    mtr.job_created_at,
    mtr.external_claimed_at,
    mtr.finished_reviewed_at

from {{ ref('agg_accenture_mtr_review') }} as mtr
