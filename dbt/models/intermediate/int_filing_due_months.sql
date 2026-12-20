-- Each month's count of ACRA entities by the month their next annual filing is due.
-- ACRA publishes only the latest register, so a month that isn't saved here is lost.
--
-- It saves due months, not a "late" count, so the definition of late can change later
-- without losing history. int_late_filings applies the definition.
--
--   - full_refresh=false makes `dango run --full-refresh` leave saved months alone.
--   - Running it again on the same release changes nothing.
--   - If ACRA corrects a month, the corrected counts replace that month's.
--   - An older copy of a month never replaces a newer one.
--
-- Industry and status are kept as published. Clean or group them downstream.
-- Deleting this model in Dango's web interface drops the table. Back it up first.

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key='data_month',
    full_refresh=false,
    on_schema_change='fail'
) }}

with entities as (

    select * from {{ ref('stg_acra__entities') }}

),

-- The 27 files are published minutes apart, so a release is dated by its last file.
release as (

    select data_month, max(published_at) as published_at
    from {{ ref('stg_acra__files') }}
    group by data_month

),

to_save as (

    select release.*
    from release
    {% if is_incremental() %}
    where not exists (
        select 1
        from {{ this }} as saved
        where saved.data_month = release.data_month
            and saved.published_at >= release.published_at
    )
    {% endif %}

)

select
    to_save.data_month,
    to_save.published_at,
    {{ published_value('entities.entity_type_description') }} as entity_type,
    {{ published_value('entities.entity_status_description') }} as entity_status,
    {{ published_value('entities.primary_ssic_code') }} as primary_ssic_code,
    -- A plain cast, so a change in ACRA's date format fails here instead of saving blanks.
    cast(date_trunc('month', cast({{ published_value('entities.account_due_date') }} as date)) as date) as due_month,
    count(*) as entity_count,
    current_timestamp as recorded_at
from entities
inner join to_save on entities.data_month = to_save.data_month
group by all
