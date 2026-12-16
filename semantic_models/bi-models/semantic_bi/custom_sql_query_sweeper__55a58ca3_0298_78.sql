{{ config(materialized='view') }}

{#
  Logical Tableau view: Customer Support / Agent Success Manager Tools /
  Custom SQL Query (custom_sql_query_sweeper).

  Catalog view.sql:
    select * from customer_support.ticket_truth_nholmes
    where date(from_unixtime(creation_time)) > date_add('month', -5, current_date)

  Implements ticket-level grain over {{ ref('ticket_truth_nholmes') }} with
  explicit columns (no SELECT *) plus Tableau calculated dimensions needed
  for catalog fields[]. The 5-month extract window is left as a query-time
  filter (not baked into the view).

  Source catalog:
  semantic_layer/prompts/src/tableau/customer_support/agent_success_manager_tools/custom_sql_query_sweeper__55a58ca3_0298_78.json
#}

select
    ttn.ticket_id,
    ttn.zendesk_ticket_id,

    ttn.creation_time,
    ttn.locale,
    ttn.first_queue_id,
    ttn.variation_id,
    ttn.transaction_id,

    ttn.most_recent_reply,
    ttn.owner,
    ttn.owner_name,

    ttn.csat,
    ttn.cs_solves,
    ttn.cs_reply_only,
    ttn.merchant_actions,
    ttn.wa_solves,
    ttn.live_chat_interactions,

    ttn.last_issue_type,
    ttn.delegated_to_merchant,
    ttn.first_reply,
    ttn.fcr,

    ttn.queue_name,
    ttn.vendor,
    ttn.is_cs,
    ttn.issue_type_string,
    ttn.parent_issue_type_string,

    ttn.hours_to_resolution,
    ttn.hours_to_first_reply,
    ttn.contact_type,
    ttn.user_id,

    ttn.escalations,
    ttn.appeals_to_wish,
    ttn.wgm,
    ttn.wss,
    ttn.cs_nps,
    ttn.refunded,

    -- varchar YYYY-MM-DD from physical table (catalog dimension creation_date)
    ttn.creation_date,
    -- date form of creation_date for MetricFlow agg_time_dimension (label ≠ creation_date)
    ttn.creation_day,
    cast(ttn.creation_month as date) as creation_month,

    ttn.reopens,
    ttn.merchant_id,
    ttn.loyal_flag,
    ttn.buyer_lifecycle,
    ttn.team,
    ttn.ticket_creation_time_string,
    ttn.most_recent_reply_time_string,

    -- Catalog calculated dimensions (bound_formula / formula)
    case
        when ttn.escalations > 0 then true
        else false
    end as escalated_to_internal,

    round(ttn.hours_to_resolution) as hours_to_resolution_bucket,

    case ttn.loyal_flag
        when 1 then 'Loyal'
        when 0 then 'Non-Loyal'
        else null
    end as loyalty,

    case
        when ttn.csat is null then false
        else true
    end as ticket_has_csat,

    case
        when ttn.refunded then 'Yes'
        else 'No'
    end as ticket_refunded,

    case
        when ttn.zendesk_ticket_id is null then false
        else true
    end as zendesk_ticket,

    -- Row-level flags for NPS / automation / escalation / refund metrics
    case ttn.cs_nps
        when 0 then 1
        when 1 then 1
        when 2 then 1
        when 3 then 1
        when 4 then 1
        when 5 then 1
        when 6 then 1
        else 0
    end as detractor,

    case ttn.cs_nps
        when 9 then 1
        when 10 then 1
        else 0
    end as promoter,

    case
        when ttn.cs_nps is not null then 1
        else 0
    end as cs_nps_response,

    case
        when ttn.csat is not null then 1
        else 0
    end as csat_response,

    case
        when ttn.owner_name = 'WA' then 1
        else 0
    end as wa_ticket_flag,

    case
        when ttn.escalations > 0 then 1
        else 0
    end as escalated_ticket_flag,

    case
        when ttn.refunded then 1
        else 0
    end as refunded_ticket_flag,

    case
        when ttn.parent_issue_type_string = 'INR' then ttn.ticket_id
        else null
    end as inr_ticket_id,

    case
        when ttn.parent_issue_type_string = 'Issue with Item' then ttn.ticket_id
        else null
    end as snad_ticket_id

from {{ ref('ticket_truth_nholmes') }} as ttn
