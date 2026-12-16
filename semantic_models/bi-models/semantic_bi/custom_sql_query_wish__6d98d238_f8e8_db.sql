{{ config(materialized='view') }}

{#
  Logical Tableau view — Supply Data / wss data for download / Custom SQL Query.

  Implements catalog view.sql over Hive refs:
    supply.merchant_quality_score a
      LEFT JOIN wish.dim_all_merchants b ON a.merchant_id = b.merchant_id

  Grain: one row per merchant_id × datestr (MQS pipeline batch), enriched
  with bd_rep and merchant_name from the merchant dimension. dim_all_merchants
  is 1:1 on merchant_id so the LEFT JOIN should not fan out.

  score_organic is score_layer3. date is merchant_quality_score.datestr
  (already cast to date in the Hive wrapper).

  Source catalog:
  semantic_layer/prompts/src/tableau/supply_data/wss_data_for_download/custom_sql_query_wish__6d98d238_f8e8_db.json
#}

select
    a.datestr as date,
    b.bd_rep,
    a.merchant_id,
    a.wss_tier,
    b.merchant_name,
    a.card_type,
    a.score_layer3 as score_organic,
    a.score,
    a.is_overwrite,
    a.rating_avg_d90,
    a.logistics_refund_count_rate_d90,
    a.quality_refund_count_rate_d90,
    a.released_to_tracking_confirmed_days_avg_d90,
    a.order_fulfillment_rate,
    a.valid_tracking_rate,
    a.repeat_ip_infringement_count,
    a.product_swapped_count,
    a.merchant_harassment_count,
    a.invalid_eu_responsible_person_count,
    a.fake_tracking_count,
    a.misleading_listing_count
from {{ ref('merchant_quality_score') }} as a
left join {{ ref('wish__dim_all_merchants') }} as b
    on a.merchant_id = b.merchant_id
