-- The change log: one row when an entity is first seen, and one each time a tracked
-- field changes. ACRA publishes only the latest register, so this table is the only
-- record of what changed. It can't be downloaded again if it is lost.
--
-- It only ever adds rows:
--   - full_refresh=false makes `dango run --full-refresh` leave it alone.
--   - Running it again on the same release adds nothing.
--   - A release older than an entity's latest row never adds a row for that entity.
--   - An entity missing from a release is reported by a test, not treated as closed.
--
-- Deleting this model in Dango's web interface drops the table. Back it up first.

{{ config(
    materialized='incremental',
    incremental_strategy='append',
    full_refresh=false,
    on_schema_change='fail'
) }}

{% set tracked = {
    'name': 'entity_name',
    'type': 'entity_type',
    'status': 'entity_status',
    'industry': 'primary_ssic_code',
    'postal code': 'postal_code',
} %}

with register as (

    select * from {{ ref('int_entities_tracked') }}

)

{% if is_incremental() %}

, latest as (

    select *
    from {{ this }}
    qualify row_number() over (partition by uen order by published_at desc) = 1

),

compared as (

    select
        register.*,
        latest.uen is null as is_first_seen,
        nullif(concat_ws(
            ', '
            {%- for label, column in tracked.items() %}
            , case when register.{{ column }} is distinct from latest.{{ column }} then '{{ label }}' end
            {%- endfor %}
        ), '') as changed_fields
    from register
    left join latest on register.uen = latest.uen
    where latest.uen is null or register.published_at > latest.published_at

)

select
    uen,
    data_month,
    published_at,
    case
        when not is_first_seen then 'changed'
        when exists (select 1 from {{ this }}) then 'added'
        else 'baseline'
    end as change_type,
    case when not is_first_seen then changed_fields end as changed_fields,
    entity_name,
    entity_type,
    entity_status,
    primary_ssic_code,
    postal_code,
    current_timestamp as recorded_at
from compared
where is_first_seen or changed_fields is not null

{% else %}

select
    uen,
    data_month,
    published_at,
    'baseline' as change_type,
    cast(null as varchar) as changed_fields,
    entity_name,
    entity_type,
    entity_status,
    primary_ssic_code,
    postal_code,
    current_timestamp as recorded_at
from register

{% endif %}
