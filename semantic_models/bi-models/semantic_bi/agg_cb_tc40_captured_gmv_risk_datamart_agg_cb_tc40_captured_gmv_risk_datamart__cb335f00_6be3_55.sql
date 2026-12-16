{{ config(materialized='view') }}

{#
  Logical Tableau view — Product Data / CB incident monthly table /
  Custom SQL Query.

  Catalog view.sql is:
    select * from risk_datamart.agg_cb_tc40_captured_gmv

  This model refs the Hive wrapper at the same pre-aggregated grain and
  adds Friday-aligned reporting date plus PSP fee / cost expressions used
  by Tableau calculated fields.

  Source catalog:
  semantic_layer/prompts/src/tableau/product_data/cb_incident_monthly_table/agg_cb_tc40_captured_gmv_risk_datamart_agg_cb_tc40_captured_gmv_risk_datamart__cb335f00_6be3_55.json
#}

select
    m.cb_tc40_reporting_grain_id,

    m.reporting_date,
    m.reporting_date_day,

    -- Tableau Friday Reporting Date:
    -- DATEADD('day',5,DATETRUNC('week', DATEADD('day',-5, reporting_date)))
    cast(
        date_add(
            'day',
            5,
            date_trunc(
                'week',
                date_add('day', -5, cast(m.reporting_date as date))
            )
        ) as date
    ) as friday_reporting_date,

    m.merchant_account,
    m.merchant_account_display,
    m.app_type_translated,
    m.shipping_country,
    m.funding_type_translated,
    m.card_type_translated,
    m.payment_type_translated,
    m.client_type_translated,
    m.riskified_response,
    m.signifyd_response,
    m.transaction_approval_source,

    m.gross_gmv,
    m.num_payment_received_txns,
    m.gmv_tc40,
    m.num_tc40,
    m.gmv_tc40_cb_distinct,
    m.num_tc40_cb_distinct,
    m.gmv_tc40_cbf_distinct,
    m.num_tc40_cbf_distinct,
    m.total_gmv_cb,
    m.total_cb_amount,
    m.num_cb,
    m.num_fraud_cb,
    m.gmv_fraud_cb,
    m.fraud_cb_amount,
    m.num_mastercard_fraud_cb,
    m.gmv_mastercard_fraud_cb,
    m.mastercard_fraud_amount,
    m.wish_eat_cost,
    m.wish_eat_cost_cnt,

    -- Tableau Card Scheme Fee (per-CB fee by merchant_account_display)
    case
        when m.merchant_account_display like '%BT%' then 1
        when lower(m.merchant_account_display) like '%adyen%' then 10
        else 0
    end as card_scheme_fee,

    -- Tableau Chargeback Fee
    case
        when m.merchant_account_display like '%BT US%' then 5
        when m.merchant_account_display like '%BT%' then 10
        when lower(m.merchant_account_display) like '%adyen%' then 10
        when lower(m.merchant_account_display) like '%stripe%' then 15
        else 0
    end as chargeback_fee,

    -- Tableau pre arb fee
    case
        when m.merchant_account_display like '%BT US%' then 5
        when m.merchant_account_display like '%BT%' then 10
        else 0
    end as pre_arb_fee,

    -- Card Scheme cost = Card Scheme Fee * Num Cb (row grain for SUM)
    -- Catalog bound_formula incorrectly substitutes merchant_account_display;
    -- implemented from Tableau formula.
    (
        case
            when m.merchant_account_display like '%BT%' then 1
            when lower(m.merchant_account_display) like '%adyen%' then 10
            else 0
        end
        * coalesce(m.num_cb, 0)
    ) as card_scheme_cost

from {{ ref('agg_cb_tc40_captured_gmv') }} as m
