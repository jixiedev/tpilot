{{ config(materialized='view') }}

{#
  Tableau logical view: Consumer Data / daustorytempversion / Custom SQL Query.

  Catalog view.sql:
    1) txns — distinct user × America/Los_Angeles txn day from
       fct_transaction_variations where is_ltd_product like 'false'
    2) dau — fct_dau_w_bots LEFT JOIN txns on user_id and date(dt)=txn_dt
       (buyer flag); LEFT JOIN dim_region_country on country_code
       (country_name)
    3) Final — aggregate at dt × user_type × client × country_name:
       count(distinct user_id) as dau plus conditional distinct
       impression / click / wishlist / ATC / cart-imp / search-imp /
       buyer users

  Extract / lookback window from view.sql left as query-time:
    dt >= CAST(current_date - interval '180' day AS varchar)
    (on both fct_transaction_variations and fct_dau_w_bots)

  dim_region_country is collapsed to latest snapshot per country_code
  (max_by country_name by dt) so the multi-snapshot Hive wrapper does
  not fan out; view.sql joined the physical table without an explicit
  collapse (typically partition-pruned to one snapshot).

  Calculated dimensions (Clients, Country, User_Type) are exposed as
  columns. Tableau parameter-driven Group field is query-time only
  (see YAML meta).

  Source catalog:
  semantic_layer/prompts/src/tableau/consumer_data/daustorytempversion/custom_sql_query_core_data__29a07ee2_c85e_2f.json
#}

with txns as (
    select
        user_id,
        cast(
            from_unixtime(transaction_timestamp, 'America/Los_Angeles') as date
        ) as txn_dt
    from {{ ref('fct_transaction_variations') }}
    where is_ltd_product like 'false'
    group by 1, 2
),

region_country as (
    select
        geo.country_code,
        max_by(geo.country_name, geo.dt) as country_name
    from {{ ref('core_data__dim_region_country') }} as geo
    group by geo.country_code
),

dau as (
    select
        a.dt,
        a.user_id,
        a.user_type,
        a.client,
        a.num_impressions,
        a.num_clicks,
        a.num_wishlists,
        a.num_a2c_actions,
        a.num_cart_impressions,
        a.num_search_impressions,
        case when b.user_id is not null then 1 else 0 end as buyer,
        c.country_name
    from {{ ref('fct_dau_w_bots') }} as a
    left join txns as b
        on a.user_id = b.user_id
        and a.dt = b.txn_dt
    left join region_country as c
        on a.country_code = c.country_code
),

agg as (
    select
        dt,
        user_type,
        client,
        country_name,
        count(distinct user_id) as dau,
        count(distinct case when num_impressions > 0 then user_id end) as impression_users,
        count(distinct case when num_clicks > 0 then user_id end) as click_users,
        count(distinct case when num_wishlists > 0 then user_id end) as wishlist_users,
        count(distinct case when num_a2c_actions > 0 then user_id end) as atc_users,
        count(distinct case when num_cart_impressions > 0 then user_id end) as cart_imp_users,
        count(distinct case when num_search_impressions > 0 then user_id end) as search_imp_users,
        count(distinct case when buyer > 0 then user_id end) as buyers
    from dau
    group by 1, 2, 3, 4
)

select
    dt,
    cast(dt as varchar) as dt_key,
    user_type,
    client,
    country_name,
    case
        when client in ('androidapp', 'androidinstantapp') then 'Android'
        when client in ('iosapp', 'ipadapp') then 'iOS'
        when client = 'mobileweb' then 'Mobileweb'
        when client = 'web' then 'Web'
        else 'Others'
    end as clients,
    case
        when country_name in (
            'Australia',
            'Brazil',
            'Canada',
            'Switzerland',
            'Germany',
            'Spain',
            'France',
            'Great Britian',
            'Italy',
            'Japan',
            'Netherlands',
            'United States of America'
        ) then country_name
        else 'ROW'
    end as country,
    case
        when user_type in ('Guest', 'Unclassified') then 'Guest'
        else user_type
    end as user_type_grouped,
    dau,
    impression_users,
    click_users,
    wishlist_users,
    atc_users,
    cart_imp_users,
    search_imp_users,
    buyers,
    case
        when user_type = 'Registered' then buyers
        else 0
    end as buyers_1,
    case
        when click_users > 0 or atc_users > 0 then click_users
    end as good_user,
    case
        when (click_users > 0 or atc_users > 0)
            and user_type != 'Registered'
        then click_users
    end as good_guest_user,
    case
        when (click_users > 0 or atc_users > 0)
            and user_type = 'Registered'
        then click_users
    end as good_reg_user,
    case
        when user_type != 'Registered' then dau
        else 0
    end as guest_dau,
    case
        when user_type = 'Registered' then dau
        else 0
    end as reg_dau
from agg
