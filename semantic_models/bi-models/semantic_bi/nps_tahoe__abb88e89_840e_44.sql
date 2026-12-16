{{ config(materialized='view') }}

{#
  Logical Tableau view — Ops Analytics / XPR Deep Dive / NPS.

  Implements catalog view.sql over Hive refs:
    sweeper.wish_experience_survey (latest submit per transaction,
      nps_score not null, excluding post_checkout_survey)

  Grain: one row per (transaction_id, survey_date, areas, answers, nps_score)
  after latest-submit dedup. promote / neutral / detract are 0/1 flags at
  that grain (SUM of IF over the deduped submit rows in the group).

  Extract window from view.sql is left as a query-time filter:
    - survey time >= to_unixtime(date_add('day', -180, current_date))

  Source catalog:
  semantic_layer/prompts/src/tableau/ops_analytics/xpr_deep_dive/nps_tahoe__abb88e89_840e_44.json
#}

with last_update as (

    select
        wes.transaction_id,
        max(wes.time) as most_recent_record
    from {{ ref('wish_experience_survey') }} as wes
    where wes.action = 'submit'
        and wes.survey_name != 'post_checkout_survey'
    group by 1

),

nps as (

    select
        a.transaction_id,
        cast(from_unixtime(a.time) as date) as survey_date,
        case
            when a.answers like '%Item%' then 'Product quality'
            when a.answers like '%Product quality%' then 'Product quality'
            when a.answers like '%Money%' then 'Product price'
            when a.answers like '%Payment%' then 'Payment and Checkout'
            when a.answers like '%Shipping%' then 'Shipping or Delivery'
            when a.answers like '%Shopping%' then 'Shopping Experience'
            when a.answers like '%price%' then 'Product price'
            when a.answers like '%Product price%' then 'Product price'
            when a.answers like '%quality%' then 'Product quality'
            when a.answers like '%Customer service%' then 'Customer Service'
            when a.answers like '%In-app shopping experience%'
                then 'In-app shopping experience'
            else 'Other'
        end as areas,
        json_extract_scalar(try_cast(a.answers as json), '$.3') as answers,
        a.nps_score,
        sum(
            if(try_cast(a.nps_score as integer) >= 9, 1, 0)
        ) as promote,
        sum(
            if(
                try_cast(a.nps_score as integer) < 9
                and try_cast(a.nps_score as integer) > 6,
                1,
                0
            )
        ) as neutral,
        sum(
            if(try_cast(a.nps_score as integer) <= 6, 1, 0)
        ) as detract
    from {{ ref('wish_experience_survey') }} as a
    inner join last_update as b
        on a.time = b.most_recent_record
        and a.transaction_id = b.transaction_id
    where a.nps_score is not null
        and a.action = 'submit'
        and a.survey_name != 'post_checkout_survey'
    group by 1, 2, 3, 4, 5

)

select
    concat(
        coalesce(nps.transaction_id, ''),
        '|',
        coalesce(cast(nps.survey_date as varchar), ''),
        '|',
        coalesce(nps.areas, ''),
        '|',
        coalesce(cast(nps.answers as varchar), ''),
        '|',
        coalesce(cast(nps.nps_score as varchar), '')
    ) as nps_tahoe_row_id,

    nps.transaction_id,
    nps.survey_date,
    nps.areas,
    nps.answers,
    nps.nps_score,
    nps.promote,
    nps.neutral,
    nps.detract,

    -- Tableau calculated dimensions over view columns
    year(nps.survey_date) as cal_year,

    case
        when try_cast(nps.nps_score as integer) > 8 then 'Promoter'
        when try_cast(nps.nps_score as integer) < 7 then 'Detractor'
        else 'Passive'
    end as nps_breakout,

    case
        when nps.answers is null then 'Null'
        else 'Answer'
    end as null_answers_flag,

    case
        when cast(nps.survey_date as varchar) in (
            '2022-01-30',
            '2022-01-31',
            '2022-02-01',
            '2022-02-02',
            '2022-02-03',
            '2022-02-04',
            '2022-02-05'
        ) then 'Error week'
        else 'Non Error Week'
    end as nps_error_flag,

    date_format(nps.survey_date, '%M') as survey_month_name,
    cast(nps.survey_date as varchar) as survey_date_str

from nps
