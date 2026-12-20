{# Tests for the change log. They live in macros/ because Dango doesn't send dbt/tests/ to the server. #}

{# At most one row per entity for each time ACRA published. #}
{% test one_row_per_entity_and_release(model) %}

select uen, published_at, count(*) as row_count
from {{ model }}
group by uen, published_at
having count(*) > 1

{% endtest %}


{# Every entity's latest row must match ACRA's current register. #}
{% test latest_version_matches_register(model, register) %}

with latest as (

    select *
    from {{ model }}
    qualify row_number() over (partition by uen order by published_at desc) = 1

)

select register.uen
from {{ register }} as register
left join latest on register.uen = latest.uen
where latest.uen is null
    or latest.entity_name is distinct from register.entity_name
    or latest.entity_type is distinct from register.entity_type
    or latest.entity_status is distinct from register.entity_status
    or latest.primary_ssic_code is distinct from register.primary_ssic_code
    or latest.postal_code is distinct from register.postal_code

{% endtest %}


{# Entities we have seen that ACRA no longer lists. ACRA keeps closed businesses, so there should be none. #}
{% test no_entities_missing_from_register(model, register) %}

select distinct uen
from {{ model }}
where uen not in (select uen from {{ register }})

{% endtest %}
