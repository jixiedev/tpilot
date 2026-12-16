{{ config(materialized='view') }}

{#
  Tableau logical view: Merchant Payable / Legal Settlement / custom_sql_query.

  Implements catalog view.sql over analytics.master_fine_creation_month_end_snapshot
  for fine_type IN ('Legal Settlement Reserved', 'Legal Settlement'). Cleans
  leading/trailing brackets on tro_number, converts local amounts to USD via
  conversion_rate, exposes local amounts, flags Wish-owned merchants, and
  truncates event times to YYYY-MM (SUBSTR 1,7).

  Grain: one row per fine_id (Legal Settlement / Reserved) in the month-end
  snapshot. Catalog GROUP BY on all projected columns is a distinct after
  tro_number cleanup; fine_id is the natural key.

  creation_month_start is derived from the truncated creation_time so MetricFlow
  has an agg_time_dimension at month grain; not selected in view.sql.

  Source catalog:
  semantic_layer/prompts/src/tableau/merchant_payable/legal_settlement/legal_settlement_snapshot__461a5307_4fc8_97.json
#}

with base1 as (
    select
        case
            when substr(mfcs.tro_number, 1, 1) = '['
            then replace(mfcs.tro_number, '[', '')
            else mfcs.tro_number
        end as tro_number,
        mfcs.phab_ticket,
        mfcs.local_currency as currency,
        mfcs.local_reversal_before / mfcs.conversion_rate as reversal_before_usd,
        mfcs.local_reversal_after / mfcs.conversion_rate as reversal_after_usd,
        mfcs.local_initial_amount / mfcs.conversion_rate as creation_amount_usd,
        mfcs.local_amount / mfcs.conversion_rate as collection_amount_usd,
        mfcs.local_reversal_before as reversal_before_local,
        mfcs.local_reversal_after as reversal_after_local,
        mfcs.local_initial_amount as creation_amount_local,
        mfcs.local_amount as collection_amount_local,
        mfcs.creation_time_pst as creation_time,
        mfcs.merchant_payment_time_pst as collection_time,
        mfcs.reversal_time_pst as reversal_time,
        mfcs.fine_id,
        mfcs.merchant_id,
        case
            when mfcs.merchant_id in (
                '5e21ca413984041f0ff82b38',
                '5e21d6ac3984042040f82d37',
                '5cb620e19bbb6725d9456752',
                '5cb628f2ef9feb61625e7717',
                '5cb636dda7173671aedef051',
                '5cb63b81d41170670debb234',
                '5cb63fa5d4117067e3ebb28c',
                '5cb64137d411706839ebb244',
                '5cb642e79bbb672e49456914',
                '5cb643fe0a65c11f6893ab77',
                '5cb64595d4117068dfebb206',
                '5cb646810a65c1201e93a90a',
                '5bd0a13aa8f4bb2739445be4',
                '5e5ffbae29e7860356073fcd',
                '5dcda67e8b4e8e29077ef4b0',
                '5cf5c0d1f9a4c07399a8cbf9',
                '5d013ea850329a4145d16f2e',
                '5e1e1b79d80ee2198345830e',
                '5a13d5f98cf0ed50dc838018',
                '59ca06c835e73b27044dcf66',
                '5a7bbd3518d92109e2dd4272',
                '56c397b82fab50172904fe5b',
                '56c39dc13a698c46737d2bfd',
                '56c3a0ce8bd26e0928022355',
                '56c6672adf108f2dc07833d9',
                '5797bb333a698c0ad6ef35a4',
                '5823a51c30879a7acb3cd3fc',
                '5887c77e4e81866033341894',
                '5bc6ce2b33d1b4717ac3dbfd',
                '5bc6e867ad3b856412de78ba',
                '5bc6d428ad3b8564a8de147f',
                '5bc6f48136a559197ca7d9a2',
                '5bc6e61ebe04c358c86c893e',
                '5bc6f5a81d74391f96a8708f',
                '5bc6eb2436a559192da7abb8',
                '5bc6d6fe55b19519919b8dad',
                '5bc6e9a855b19521bc9b8667',
                '586ca855ec1a97261dbd0126',
                '59118ad865c3134e54414e9e',
                '586ca80d6142f06b75b144e2',
                '5a13e3b2fd9db8054198677e',
                '5a13d5e67ce75c448aea52eb',
                '598d1d474b913a7772f51a72',
                '5bc0150dcee7f36a9ddde5df',
                '5bc0129782a924203d0443cb',
                '5bbc58857d00341a725d81b4',
                '5a677fa5149ff839383eaf85',
                '596923cb0e2d8929a231f635',
                '5d4df4b61d9a8e5420bcb21c',
                '5defe2597663b81bd2448b63'
            )
            then true
            else false
        end as is_wish_owned
    from {{ ref('master_fine_creation_month_end_snapshot') }} as mfcs
    where mfcs.fine_type in ('Legal Settlement Reserved', 'Legal Settlement')
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17
),

base2 as (
    select
        case
            when substr(tro_number, -1, 1) = ']'
            then replace(tro_number, ']', '')
            else tro_number
        end as tro_number,
        phab_ticket,
        currency,
        reversal_before_usd,
        reversal_after_usd,
        creation_amount_usd,
        collection_amount_usd,
        reversal_before_local,
        reversal_after_local,
        creation_amount_local,
        collection_amount_local,
        creation_time,
        collection_time,
        reversal_time,
        fine_id,
        merchant_id,
        is_wish_owned
    from base1
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17
)

select
    tro_number,
    phab_ticket,
    currency,
    reversal_before_usd,
    reversal_after_usd,
    creation_amount_usd,
    collection_amount_usd,
    reversal_before_local,
    reversal_after_local,
    creation_amount_local,
    collection_amount_local,
    substr(creation_time, 1, 7) as creation_time,
    substr(collection_time, 1, 7) as collection_time,
    substr(reversal_time, 1, 7) as reversal_time,
    fine_id,
    merchant_id,
    is_wish_owned,
    -- MetricFlow agg_time_dimension at month grain; not in view.sql.
    cast(concat(substr(creation_time, 1, 7), '-01') as date) as creation_month_start
from base2
group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18
