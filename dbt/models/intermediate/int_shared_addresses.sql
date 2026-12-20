-- Postal codes where 1,000 or more live businesses are registered: mostly office services that give
-- many firms one registered address. A business there may trade elsewhere, or hardly at all.

select
    postal_code,
    count(*) as live_businesses
from {{ ref('int_entities_current') }}
where status_group = 'live' and postal_code is not null
group by postal_code
having count(*) >= {{ var('shared_address_min') }}
