{# Tests for the saved filing counts. They live in macros/ because Dango doesn't send dbt/tests/ to the server. #}

{# At most one row for each combination of the given columns. Blanks count as a value. #}
{% test one_row_per(model, columns) %}

select {{ columns | join(', ') }}, count(*) as row_count
from {{ model }}
group by {{ columns | join(', ') }}
having count(*) > 1

{% endtest %}


{# The saved counts for the loaded month must add up to the entities in ACRA's register. #}
{% test saved_counts_match_register(model, register) %}

with register as (

    select data_month, count(*) as entity_count
    from {{ register }}
    group by data_month

),

saved as (

    select data_month, sum(entity_count) as entity_count
    from {{ model }}
    group by data_month

)

select register.data_month, register.entity_count, saved.entity_count as saved_count
from register
left join saved on register.data_month = saved.data_month
where saved.entity_count is distinct from register.entity_count

{% endtest %}
