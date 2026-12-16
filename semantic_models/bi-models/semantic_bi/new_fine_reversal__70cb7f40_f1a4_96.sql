{{ config(materialized='view') }}

{#
  Tableau logical view: Merchant Payable / Monthly Merchant Fines for Jessica /
  custom_sql_query (new_fine_reversal__70cb7f40_f1a4_96).

  Catalog view.sql dedups analytics.master_fine_creation on all selected
  columns, then aggregates to:
    creation_pst (YYYY-MM) × fine_type × local_currency ×
    merchant_payment_pst (YYYY-MM) × infraction_subreason × wish_owned ×
    reversal_time (YYYY-MM-DD)
  with SUM of local_* and reversal_amount.

  This model keeps fine_id grain so MetricFlow can reproduce those rollups
  via sum + group-by. creation_pst / merchant_payment_pst are month-start
  dates (equivalent to substr(..., 1, 7)); reversal_time is day.

  Source catalog:
  semantic_layer/prompts/src/tableau/merchant_payable/monthly_merchant_fines_for_jessica/new_fine_reversal__70cb7f40_f1a4_96.json
#}

select
    mfc.fine_id,
    mfc.merchant_id,

    -- view.sql: substr(creation_time_pst, 1, 7) AS creation_pst (month grain)
    cast(date_trunc('month', mfc.creation_day) as date) as creation_pst,

    mfc.fine_type,
    mfc.local_currency,

    -- view.sql: substr(merchant_payment_time_pst, 1, 7) AS merchant_payment_pst
    case
        when mfc.merchant_payment_day is not null
        then cast(date_trunc('month', mfc.merchant_payment_day) as date)
        else null
    end as merchant_payment_pst,

    mfc.infraction_subreason,

    -- view.sql: CASE WHEN merchant_id IN (...) THEN 'x' ELSE '' END AS wish_owned
    case
        when mfc.merchant_id in (
            '1',
            '5b5653804543f458dfe506df',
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
            '5dcda67e8b4e8e29077ef4b0',
            '5cf5c0d1f9a4c07399a8cbf9',
            '5d013ea850329a4145d16f2e',
            '5e1e1b79d80ee2198345830e',
            '5dc07b0f1efbf18bd85d05b7',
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
            '5d4df4b61d9a8e5420bcb21c'
        ) then 'x'
        else ''
    end as wish_owned,

    -- view.sql: SUBSTR(reversal_time_pst, 1, 10) AS reversal_time (day grain)
    mfc.reversal_day as reversal_time,

    mfc.local_initial_amount,
    mfc.local_amount,
    mfc.local_reversal_before,
    mfc.local_reversal_after,
    mfc.reversal_amount
from {{ ref('master_fine_creation') }} as mfc
