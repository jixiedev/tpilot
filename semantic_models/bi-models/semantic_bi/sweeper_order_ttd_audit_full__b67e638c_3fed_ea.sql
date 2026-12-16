{{ config(materialized='view') }}

{#
  Tableau logical view: Logistics / TTD estimation revised testing v2 -Tahoe /
  Custom SQL Query.

  Implements catalog view.sql as a join of:
    1) CN-origin displayed-max-TTD approx_percentiles from order_ttd_audit
       (per-program + 'All Programs' UNION ALL rollup)
    2) empirical over_p*_ttd + total_released_orders from
       logistics_monitoring_ttd_1yr (All Channels / All Types / All orders /
       day grain; exclude All Countries)

  Pre-aggregated because MetricFlow cannot reproduce approx_percentile.
  origin_country = 'CN' and logistics rollup filters are preserved (define
  the statistical object). dt >= '2022-01-01' is left as a query-time
  extract window.

  Source catalog:
  semantic_layer/prompts/src/tableau/logistics/ttd_estimation_revised_testing_v2_tahoe/sweeper_order_ttd_audit_full__b67e638c_3fed_ea.json
#}

with audit as (

    select
        dt,
        delivery_program,
        destination_country,
        approx_percentile(max_ttd, 0.15) as p15_displayed_max_ttd,
        approx_percentile(max_ttd, 0.3) as p30_displayed_max_ttd,
        approx_percentile(max_ttd, 0.75) as p75_displayed_max_ttd,
        approx_percentile(max_ttd, 0.5) as p50_displayed_max_ttd,
        approx_percentile(max_ttd, 0.7) as p70_displayed_max_ttd,
        approx_percentile(max_ttd, 0.9) as p90_displayed_max_ttd
    from {{ ref('order_ttd_audit') }}
    where origin_country = 'CN'
    group by 1, 2, 3

    union all

    select
        dt,
        'All Programs' as delivery_program,
        destination_country,
        approx_percentile(max_ttd, 0.15) as p15_displayed_max_ttd,
        approx_percentile(max_ttd, 0.3) as p30_displayed_max_ttd,
        approx_percentile(max_ttd, 0.75) as p75_displayed_max_ttd,
        approx_percentile(max_ttd, 0.5) as p50_displayed_max_ttd,
        approx_percentile(max_ttd, 0.7) as p70_displayed_max_ttd,
        approx_percentile(max_ttd, 0.9) as p90_displayed_max_ttd
    from {{ ref('order_ttd_audit') }}
    where origin_country = 'CN'
    group by 1, 2, 3

)

select
    b.release_date,
    a.delivery_program,
    a.destination_country,
    a.p15_displayed_max_ttd,
    a.p30_displayed_max_ttd,
    a.p75_displayed_max_ttd,
    a.p50_displayed_max_ttd,
    a.p70_displayed_max_ttd,
    a.p90_displayed_max_ttd,
    b.over_p15_ttd,
    b.over_p30_ttd,
    b.over_p45_ttd,
    b.over_p50_ttd,
    b.over_p60_ttd,
    b.over_p75_ttd,
    b.over_p80_ttd,
    b.over_p90_ttd,
    b.total_released_orders
from audit as a
inner join {{ ref('logistics_monitoring_ttd_1yr') }} as b
    on a.dt = b.release_date
    and a.delivery_program = b.delivery_program
    and a.destination_country = b.dim_shipping_country
where b.dim_shipping_country <> 'All Countries'
  and b.sensitivity_type = 'All Types'
  and b.is_124_order = 'All orders'
  and b.order_channel = 'All Channels'
  and b.interval_type = 'day'
