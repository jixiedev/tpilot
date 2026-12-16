{{ config(materialized='view') }}

{#
  Logical Tableau view — Logistics / Logistics Finance Dashboard New /
  custom_sql_query (finance_monthly_purchase_breakdown_lm_ds_1y).

  Implements catalog view.sql over
  wishpost.finance_monthly_purchase_breakdown_lm_ds_1y: select the latest
  snapshot partition (dt in (select max(dt) ...)). Each partition is a
  full rolling ~1-year LM + DS purchase-cost rebuild; the max(dt)
  filter is required to avoid multi-partition double-count.

  Grain: one row per (sales_date, country, region, is_124,
  business_type, purchase_pricing_channel, purchase_channel,
  purchase_logistics_supplier, purchase_warehouse_supplier,
  purchase_large_cargo_supplier) within the latest dt partition.

  sales_day is cast(sales_date) for MetricFlow agg_time_dimension
  (view.sql exposes raw sales_date via select *). delivery_program is
  a SELECT expression for the Tableau calculated field (CASE over
  business_type).

  Source catalog:
  semantic_layer/prompts/src/tableau/logistics/logistics_finance_dashboard_new/finance_monthly_purchase_breakdown_lm_ds_1y__6d6c09b7_2f42_a7.json
#}

select
    pbd.dt,
    pbd.sales_date,
    cast(pbd.sales_date as date) as sales_day,
    pbd.country,
    pbd.region,
    pbd.business_type,
    pbd.is_124,
    pbd.purchase_pricing_channel,
    pbd.purchase_channel,
    pbd.purchase_logistics_supplier,
    pbd.purchase_warehouse_supplier,
    pbd.purchase_large_cargo_supplier,
    pbd.volume,
    pbd.weight,
    pbd.purchase_logistics_fee,
    pbd.purchase_other_fees,
    pbd.purchase_insurance_fee,
    pbd.purchase_volumetric_fee,
    pbd.purchase_warehouse_fee,
    pbd.purchase_large_cargo_fee,
    pbd.purchase_vat_fee,
    pbd.time,
    case
        when pbd.business_type in ('A+', 'A+ Combined') then 'A+'
        when pbd.business_type in ('Fusion', 'Fusion Combined') then 'Fusion'
        when pbd.business_type in ('EPC', 'EPC Combined') then 'EPC'
        when pbd.business_type in ('Smart', 'Smart Combined') then 'Smart'
        when pbd.business_type = 'Dropship' then 'Dropship'
        when pbd.business_type = 'FBW' then 'FBW'
        else 'Others'
    end as delivery_program
from {{ ref('finance_monthly_purchase_breakdown_lm_ds_1y') }} as pbd
where pbd.dt in (
    select max(dt)
    from {{ ref('finance_monthly_purchase_breakdown_lm_ds_1y') }}
)
