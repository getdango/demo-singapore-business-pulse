-- ACRA's latest register, cleaned: one row per entity, with its industry. Names are left out
-- because no analysis needs them.

with entities as (

    select
        uen,
        {{ published_value('entity_type_description') }} as entity_type,
        {{ published_value('entity_status_description') }} as entity_status,
        cast({{ published_value('registration_incorporation_date') }} as date) as registered_on,
        lpad({{ published_value('primary_ssic_code') }}, 5, '0') as ssic_code,
        {{ published_value('postal_code') }} as postal_code,
        cast({{ published_value('account_due_date') }} as date) as filing_due_on,
        data_month
    from {{ ref('stg_acra__entities') }}

)

select
    entities.uen,
    entities.entity_type,
    case entities.entity_type
        when 'Local Company' then 'company'
        when 'Sole Proprietorship/ Partnership' then 'sole proprietor or partnership'
        when 'Limited Liability Partnership' then 'LLP'
        when 'Foreign Company Branch' then 'foreign branch'
        when 'Limited Partnership' then 'limited partnership'
    end as entity_type_group,
    entities.entity_status,
    statuses.status_group,
    entities.registered_on,
    entities.ssic_code,
    map.industry_id,
    map.sector_id,
    entities.postal_code,
    entities.filing_due_on,
    entities.data_month
from entities
left join {{ ref('entity_statuses') }} as statuses using (entity_status)
left join {{ ref('int_industry_map') }} as map using (ssic_code)
