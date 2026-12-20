-- The fields the change log follows, for every entity in ACRA's latest release.
--
-- Values stay as ACRA publishes them, apart from trimming and turning "na" into null.
-- Don't clean or group them here: int_entity_versions compares them month to month, so
-- any change to this logic would look like a change to every business. Do that downstream.

{{ config(materialized='view') }}

with entities as (

    select * from {{ ref('stg_acra__entities') }}

),

files as (

    select * from {{ ref('stg_acra__files') }}

)

select
    entities.uen,
    {{ published_value('entities.entity_name') }} as entity_name,
    {{ published_value('entities.entity_type_description') }} as entity_type,
    {{ published_value('entities.entity_status_description') }} as entity_status,
    {{ published_value('entities.primary_ssic_code') }} as primary_ssic_code,
    {{ published_value('entities.postal_code') }} as postal_code,
    entities.data_month,
    files.published_at
from entities
inner join files on entities.source_file = files.letter
