{{ config(materialized='view') }}

{#
  Logical Tableau view: Brand Protection / VCPE Metrics / Custom SQL Query.

  Grain: one row per Hive partition day (metric_day) with pre-aggregated
  distinct-job inbound/outbound counts for VCPE EverC ML and VCPE audit
  (normal + in-house) queues. Implements catalog view.sql over Hive refs;
  does not rewrite the physical models.

  Spine is daily YELLOW-tier EverC inbound (vcpe). Other series LEFT JOIN
  on the same partition day. Extract window dt >= '2023-03-01' is left as
  a query-time filter (not baked).

  Catalog:
  semantic_layer/prompts/src/tableau/brand_protection/vcpe_metrics/custom_sql_query_sweeper__63118e50_7225_20.json
#}

with vcpe as (
    select
        cast(everc.dt as date) as metric_day,
        count(distinct everc.job_id) as vcpe_inbound_jobs
    from {{ ref('ip_violation_everc_ml_job_result') }} as everc
    where everc.risk_tier = 'YELLOW'
    group by 1
),

vcpe_audit as (
    select
        cast(evt.dt as date) as metric_day,
        count(distinct evt.tagging_job_id) as vcpe_audit_inbound_jobs
    from {{ ref('ipv_audit_events') }} as evt
    where evt.is_vcpe = true
      and evt.queue_type = 1
      and evt.action = 1
    group by 1
),

vcpe_audit_in_house as (
    select
        cast(evt.dt as date) as metric_day,
        count(distinct evt.tagging_job_id) as vcpe_audit_in_house_inbound_jobs
    from {{ ref('ipv_audit_events') }} as evt
    where evt.is_vcpe = true
      and evt.queue_type != 1
    group by 1
),

reg as (
    select
        cast(tt.dt as date) as metric_day,
        count(distinct tt.job_id) as vcpe_outbound_jobs
    from {{ ref('true_tags') }} as tt
    where tt.action = 122
      and tt.source = 600
      and tt.user_id != '6328b0fc2e568d193aad4110'  -- ipvrobot
    group by 1
),

audit as (
    select
        cast(iar.load_dt as date) as metric_day,
        count(distinct iar.tagging_job_id) as vcpe_audit_outbound_jobs
    from {{ ref('ipv_audit_results') }} as iar
    where iar.tagging_job_id in (
            select evt.tagging_job_id
            from {{ ref('ipv_audit_events') }} as evt
            where evt.is_vcpe = true
        )
      and iar.queue_type = 1
    group by 1
),

audit_in_house as (
    select
        cast(iar.load_dt as date) as metric_day,
        count(distinct iar.tagging_job_id) as vcpe_audit_in_house_outbound_jobs
    from {{ ref('ipv_audit_results') }} as iar
    where iar.tagging_job_id in (
            select evt.tagging_job_id
            from {{ ref('ipv_audit_events') }} as evt
            where evt.is_vcpe = true
        )
      and iar.queue_type != 1
    group by 1
)

select
    cast(vcpe.metric_day as varchar) as vcpe_metrics_day_id,
    vcpe.metric_day,
    vcpe.vcpe_inbound_jobs,
    reg.vcpe_outbound_jobs,
    vcpe_audit.vcpe_audit_inbound_jobs,
    audit.vcpe_audit_outbound_jobs,
    vcpe_audit_in_house.vcpe_audit_in_house_inbound_jobs,
    audit_in_house.vcpe_audit_in_house_outbound_jobs
from vcpe
left join vcpe_audit
    on vcpe.metric_day = vcpe_audit.metric_day
left join vcpe_audit_in_house
    on vcpe.metric_day = vcpe_audit_in_house.metric_day
left join reg
    on vcpe.metric_day = reg.metric_day
left join audit
    on vcpe.metric_day = audit.metric_day
left join audit_in_house
    on vcpe.metric_day = audit_in_house.metric_day
