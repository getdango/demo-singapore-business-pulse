-- Companies struck off each month, split by who started it: ACRA, or the company itself.
--
-- The Government Gazette has given the legal section behind each strike-off since February 2026:
-- section 344 means ACRA struck the company off, and 344A that the company applied. ACRA works in
-- bursts, so a jump in closures can be a clean-up rather than businesses failing.
--
-- Companies only. LLPs come under different sections, and other business types aren't in the Gazette.

with struck_off as (

    select
        cast(date_trunc('month', gazette.struck_off_date) as date) as month,
        unnest(['all', entities.sector_id, entities.industry_id]) as industry_id,
        gazette.legal_section
    from {{ ref('stg_gazette__struck_off') }} as gazette
    inner join {{ ref('int_entities_current') }} as entities using (uen)
    where gazette.legal_section in ('S344', 'S344A')

)

select
    struck_off.month,
    industries.industry_id,
    industries.level,
    industries.industry,
    count(*) filter (struck_off.legal_section = 'S344') as by_acra,
    count(*) filter (struck_off.legal_section = 'S344A') as by_company
from struck_off
inner join {{ ref('industries') }} as industries using (industry_id)
group by all
