-- Each SSIC code in ACRA's register, with its industry and sector.
-- The longest matching prefix wins, so 47103 goes to department stores, not other retail.

with codes as (

    -- ACRA drops the leading zero from codes such as 01119.
    select distinct lpad({{ published_value('primary_ssic_code') }}, 5, '0') as ssic_code
    from {{ ref('stg_acra__entities') }}
    where {{ published_value('primary_ssic_code') }} is not null

),

matched as (

    select codes.ssic_code, prefixes.industry_id
    from codes
    left join {{ ref('industry_ssic_prefixes') }} as prefixes
        on starts_with(codes.ssic_code, prefixes.ssic_prefix)
    qualify row_number() over (
        partition by codes.ssic_code order by length(prefixes.ssic_prefix) desc
    ) = 1

)

select
    matched.ssic_code,
    matched.industry_id,
    industries.industry,
    industries.sector_id,
    sectors.industry as sector
from matched
left join {{ ref('industries') }} as industries using (industry_id)
left join {{ ref('industries') }} as sectors on industries.sector_id = sectors.industry_id
