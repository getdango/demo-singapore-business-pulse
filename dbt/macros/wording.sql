{# Numbers as plain words, so every model phrases them the same way. #}

{# 0.12 -> '+12%', -0.004 -> '0%' #}
{% macro signed_percent(value) %}
case
    when round(100 * ({{ value }})) = 0 then '0%'
    else printf('%+d%%', round(100 * ({{ value }}))::int)
end
{% endmacro %}


{# 0.12 -> 'grew 12%', -0.03 -> 'fell 3%', 0.004 -> 'barely changed' #}
{% macro change_in_words(value) %}
case
    when abs({{ value }}) < 0.01 then 'barely changed'
    when {{ value }} > 0 then printf('grew %d%%', round(100 * ({{ value }}))::int)
    else printf('fell %d%%', round(-100 * ({{ value }}))::int)
end
{% endmacro %}


{# 0.123 -> '12%' #}
{% macro percent(value) %}
printf('%d%%', round(100 * ({{ value }}))::int)
{% endmacro %}


{# 'better' or 'worse' when a gap is at least `size`, where a positive gap is good for a business. #}
{% macro better_or_worse(gap, size) %}
case
    when {{ gap }} is null then 'no figure'
    when {{ gap }} >= {{ size }} then 'better'
    when {{ gap }} <= -{{ size }} then 'worse'
    else 'similar'
end
{% endmacro %}
