{{ config(materialized='view') }}

{#
  Logical Tableau view — Product Data / CB incident monthly table /
  Custom SQL Query.

  Catalog view.sql is:
    select * from risk_datamart.agg_daily_cb_representment

  This model refs the Hive wrapper at the same pre-aggregated grain and
  adds PSP fee / cost expressions used by Tableau calculated fields.
  Fee CASE logic is taken from catalog fields[].formula (bound_formula
  incorrectly substitutes merchant_account_display for fee rates).

  Source catalog:
  semantic_layer/prompts/src/tableau/product_data/cb_incident_monthly_table/agg_daily_cb_representment_risk_datamart_agg_daily_cb_representment_risk_datamart__ce6b4f61_c41b_c9.json
#}

select
    cb.cb_representment_row_id,

    cast(cb.cb_received_date as date) as cb_received_date,
    cb.payment_type_name,
    cb.dispute_type_name,
    cb.primeiropay_cb,
    cb.primeiropay_cb_name,
    cb.merchant_account_display,
    cb.transaction_approval_source,
    cb.reason,
    cb.reason_code,
    cb.cb_type,
    cb.shipping_country,
    cb.card_type_translated,
    cb.client_type_translated,
    cb.price_bucket,
    cb.issuer,
    cb.refund,
    cb.refund_name,

    cb.received_cb_num,
    cb.contested_cb_cnt,
    cb.contested_won_cnt,
    cb.cb_gmv,
    cb.cb_amount_usd,
    cb.contested_cb_gmv,
    cb.contested_cb_amount_usd,
    cb.total_won_amount,
    cb.total_won_amount_usd,
    cb.total_won_amount_usd_all,
    cb.lost_contested_cb_cnt,
    cb.total_lost_cb_all,
    cb.total_lost_amt_contested,
    cb.total_lost_amount_contested_usd,
    cb.total_lost_amt_all,
    cb.total_lost_amt_all_usd,

    -- Tableau Card Scheme Fee (based on cb received)
    case
        when cb.merchant_account_display like '%BT%' then 1
        when lower(cb.merchant_account_display) like '%adyen%' then 10
        else 0
    end as card_scheme_fee,

    -- Tableau Chargeback Fee (based on cbs received)
    case
        when cb.merchant_account_display like '%BT US%' then 5
        when cb.merchant_account_display like '%BT%' then 10
        when lower(cb.merchant_account_display) like '%adyen%' then 10
        when lower(cb.merchant_account_display) like '%stripe%' then 15
        when lower(cb.merchant_account_display) like '%paypal%' then 20
        else 0
    end as chargeback_fee,

    -- Tableau Pre-arb fee (based on pre-arb received)
    case
        when cb.merchant_account_display like '%BT US%' then 5
        when cb.merchant_account_display like '%BT%' then 10
        else 0
    end as pre_arb_fee,

    -- Tableau Pre-arb cnt
    case
        when cb.dispute_type_name like '%PREARB%' then coalesce(cb.received_cb_num, 0)
        else 0
    end as pre_arb_cnt,

    -- Card Scheme Cost = Card Scheme Fee * Received Cb Num
    (
        case
            when cb.merchant_account_display like '%BT%' then 1
            when lower(cb.merchant_account_display) like '%adyen%' then 10
            else 0
        end
        * coalesce(cb.received_cb_num, 0)
    ) as card_scheme_cost,

    -- Chargeback Cost = Chargeback Fee * Received Cb Num
    (
        case
            when cb.merchant_account_display like '%BT US%' then 5
            when cb.merchant_account_display like '%BT%' then 10
            when lower(cb.merchant_account_display) like '%adyen%' then 10
            when lower(cb.merchant_account_display) like '%stripe%' then 15
            when lower(cb.merchant_account_display) like '%paypal%' then 20
            else 0
        end
        * coalesce(cb.received_cb_num, 0)
    ) as chargeback_cost,

    -- Pre-arb cost = Pre-arb fee * Pre-arb cnt
    (
        case
            when cb.merchant_account_display like '%BT US%' then 5
            when cb.merchant_account_display like '%BT%' then 10
            else 0
        end
        * case
            when cb.dispute_type_name like '%PREARB%' then coalesce(cb.received_cb_num, 0)
            else 0
        end
    ) as pre_arb_cost,

    -- Fixed Cost = Chargeback Cost + Pre-arb cost + Card Scheme Cost
    (
        (
            case
                when cb.merchant_account_display like '%BT US%' then 5
                when cb.merchant_account_display like '%BT%' then 10
                when lower(cb.merchant_account_display) like '%adyen%' then 10
                when lower(cb.merchant_account_display) like '%stripe%' then 15
                when lower(cb.merchant_account_display) like '%paypal%' then 20
                else 0
            end
            * coalesce(cb.received_cb_num, 0)
        )
        + (
            case
                when cb.merchant_account_display like '%BT US%' then 5
                when cb.merchant_account_display like '%BT%' then 10
                else 0
            end
            * case
                when cb.dispute_type_name like '%PREARB%' then coalesce(cb.received_cb_num, 0)
                else 0
            end
        )
        + (
            case
                when cb.merchant_account_display like '%BT%' then 1
                when lower(cb.merchant_account_display) like '%adyen%' then 10
                else 0
            end
            * coalesce(cb.received_cb_num, 0)
        )
    ) as fixed_cost,

    -- Fixed Cost for Chargeback Contested
    -- = (Chargeback Fee * Contested Cb Cnt) + Pre-arb cost
    --   + (Card Scheme Fee * Contested Cb Cnt)
    (
        (
            case
                when cb.merchant_account_display like '%BT US%' then 5
                when cb.merchant_account_display like '%BT%' then 10
                when lower(cb.merchant_account_display) like '%adyen%' then 10
                when lower(cb.merchant_account_display) like '%stripe%' then 15
                when lower(cb.merchant_account_display) like '%paypal%' then 20
                else 0
            end
            * coalesce(cb.contested_cb_cnt, 0)
        )
        + (
            case
                when cb.merchant_account_display like '%BT US%' then 5
                when cb.merchant_account_display like '%BT%' then 10
                else 0
            end
            * case
                when cb.dispute_type_name like '%PREARB%' then coalesce(cb.received_cb_num, 0)
                else 0
            end
        )
        + (
            case
                when cb.merchant_account_display like '%BT%' then 1
                when lower(cb.merchant_account_display) like '%adyen%' then 10
                else 0
            end
            * coalesce(cb.contested_cb_cnt, 0)
        )
    ) as fixed_cost_for_chargeback_contested

from {{ ref('agg_daily_cb_representment') }} as cb
