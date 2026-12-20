{# A value as ACRA published it, trimmed, with its "na" marker and blanks turned into null. #}
{% macro published_value(column) -%}
    case when lower(trim({{ column }})) not in ('', 'na') then trim({{ column }}) end
{%- endmacro %}
