{{ config(materialized='view') }}

{#
  Tableau logical view: Relevancy / [Stage] Zima Blue Page and Collection
  Statistics / latency.

  Grain: one row per (datetime, request_type, identity, page_version) where
  datetime is the UTC hour-bucket start (date_add('hour', hr, cast(dt as
  timestamp))) and identity is COALESCE(page_code, collection_handle).
  Percentile columns are approx_percentile(response_latency, …) at that grain
  — MetricFlow cannot reproduce approx_percentile, so they stay pre-aggregated.

  Implements view.sql over gateway_requests_clean via ref(). Extract window
  (dt >= 2023-09-01) is left as a query-time filter.
#}

with aggregated as (

    select
        hour_start_utc as datetime,
        request_type,
        request_identity as identity,
        page_version,
        approx_percentile(response_latency, 0.9) as percentile_90,
        approx_percentile(response_latency, 0.95) as percentile_95,
        approx_percentile(response_latency, 0.99) as percentile_99
    from {{ ref('gateway_requests_clean') }}
    group by 1, 2, 3, 4

)

select
    concat(
        cast(datetime as varchar),
        '|',
        coalesce(request_type, ''),
        '|',
        coalesce(identity, ''),
        '|',
        coalesce(page_version, '')
    ) as latency_row_id,
    datetime,
    request_type,
    identity,
    page_version,
    percentile_90,
    percentile_95,
    percentile_99
from aggregated
