-- 학부모 출결 링크(#s=)용: 학생 학교급·학년에 맞는 숙제 항목을 반환합니다.

create or replace function public.parent_view(
  p_token text,
  p_days integer default null::integer
)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  s public.students%rowtype;
  ac public.academies%rowtype;
  today date := (now() at time zone 'Asia/Seoul')::date;
  labels jsonb;
  selected_items jsonb;
  school_info jsonb := '{}'::jsonb;
  homework_by_grade jsonb := '{}'::jsonb;
  homework_common_counts jsonb := '{}'::jsonb;
  homework_common_selections jsonb := '{}'::jsonb;
  school_info_text text;
  homework_by_grade_text text;
  homework_common_counts_text text;
  homework_common_selections_text text;
  selected_grade_items jsonb;
  selected_common_items jsonb;
  common_count integer := 0;
  grade_key text;
  rows_json jsonb;
  reports_json jsonb;
  from_day date;
begin
  if p_token is null or length(p_token) < 32 then
    return null;
  end if;

  select * into s from public.students where token = p_token;
  if not found then
    return null;
  end if;

  select * into ac from public.academies where owner_id = s.owner_id;
  p_days := case when p_days is null or p_days <= 0 then 400 else least(p_days, 400) end;
  from_day := greatest(
    coalesce(ac.start_date, date '2000-01-01'),
    coalesce(s.since, date '2000-01-01')
  );

  selected_items := coalesce(ac.items, '[]'::jsonb);
  select x.entry -> 'items' ->> 0 into school_info_text
  from jsonb_array_elements(coalesce(ac.report_defaults, '[]'::jsonb)) as x(entry)
  where x.entry ->> 'key' = '__student_school_info__'
  limit 1;
  if coalesce(school_info_text, '') <> '' then
    begin school_info := school_info_text::jsonb; exception when others then school_info := '{}'::jsonb; end;
  end if;
  grade_key := coalesce(school_info -> s.id::text ->> 'schoolLevel', '') || ':' || coalesce(school_info -> s.id::text ->> 'grade', '');
  if grade_key <> ':' then
    select x.entry -> 'items' ->> 0 into homework_by_grade_text
    from jsonb_array_elements(coalesce(ac.report_defaults, '[]'::jsonb)) as x(entry)
    where x.entry ->> 'key' = '__homework_by_grade__'
    limit 1;
    if coalesce(homework_by_grade_text, '') <> '' then
      begin homework_by_grade := homework_by_grade_text::jsonb; exception when others then homework_by_grade := '{}'::jsonb; end;
    end if;
    select x.entry -> 'items' ->> 0 into homework_common_counts_text
    from jsonb_array_elements(coalesce(ac.report_defaults, '[]'::jsonb)) as x(entry)
    where x.entry ->> 'key' = '__homework_common_counts__'
    limit 1;
    if coalesce(homework_common_counts_text, '') <> '' then
      begin homework_common_counts := homework_common_counts_text::jsonb; exception when others then homework_common_counts := '{}'::jsonb; end;
    end if;
    select x.entry -> 'items' ->> 0 into homework_common_selections_text
    from jsonb_array_elements(coalesce(ac.report_defaults, '[]'::jsonb)) as x(entry)
    where x.entry ->> 'key' = '__homework_common_selections__'
    limit 1;
    if coalesce(homework_common_selections_text, '') <> '' then
      begin homework_common_selections := homework_common_selections_text::jsonb; exception when others then homework_common_selections := '{}'::jsonb; end;
    end if;
    if homework_by_grade ? grade_key or homework_common_counts ? grade_key or homework_common_selections ? grade_key then
      selected_grade_items := coalesce(homework_by_grade -> grade_key, '[]'::jsonb);
      if homework_common_selections ? grade_key then
        select coalesce(jsonb_agg(c.e order by c.ord), '[]'::jsonb) into selected_common_items
        from jsonb_array_elements(coalesce(ac.items, '[]'::jsonb)) with ordinality as c(e, ord)
        where c.e ->> 'id' in (
          select jsonb_array_elements_text(coalesce(homework_common_selections -> grade_key, '[]'::jsonb))
        );
        common_count := least(5, jsonb_array_length(selected_common_items));
      else
        if homework_common_counts ? grade_key then
          common_count := greatest(0, least(5, coalesce((homework_common_counts ->> grade_key)::integer, 0)));
        else
          select coalesce(min(c.ord) - 1, least(5, jsonb_array_length(coalesce(ac.items, '[]'::jsonb)), jsonb_array_length(selected_grade_items)))
            into common_count
          from jsonb_array_elements(coalesce(ac.items, '[]'::jsonb)) with ordinality as c(e, ord)
          left join jsonb_array_elements(selected_grade_items) with ordinality as g(e, ord) on g.ord = c.ord
          where c.ord <= 5 and c.e ->> 'label' is distinct from g.e ->> 'label';
          select coalesce(jsonb_agg(g.e order by g.ord), '[]'::jsonb) into selected_grade_items
          from jsonb_array_elements(coalesce(homework_by_grade -> grade_key, '[]'::jsonb)) with ordinality as g(e, ord)
          where g.ord > common_count;
        end if;
        select coalesce(jsonb_agg(c.e order by c.ord), '[]'::jsonb) into selected_common_items
        from jsonb_array_elements(coalesce(ac.items, '[]'::jsonb)) with ordinality as c(e, ord)
        where c.ord <= common_count;
      end if;
      selected_items := coalesce(selected_common_items, '[]'::jsonb) || coalesce(selected_grade_items, '[]'::jsonb);
    end if;
  end if;

  select coalesce(jsonb_agg(x.e ->> 'label' order by x.ord), '[]'::jsonb)
    into labels
  from jsonb_array_elements(coalesce(selected_items, '[]'::jsonb))
    with ordinality as x(e, ord)
  where x.ord <= 5;

  select coalesce(jsonb_agg(
    jsonb_build_array(
      to_char(d.day, 'YYYY-MM-DD'),
      coalesce(a.status, ''),
      (
        select coalesce(string_agg(coalesce(h.status, '-'), '' order by x.ord), '')
        from jsonb_array_elements(coalesce(selected_items, '[]'::jsonb))
          with ordinality as x(e, ord)
        left join public.homework h
          on h.owner_id = s.owner_id
          and h.student_id = s.id
          and h.day = d.day
          and h.item_id = x.e ->> 'id'
        where x.ord <= 5
      )
    ) order by d.day desc
  ), '[]'::jsonb)
    into rows_json
  from generate_series(today - (p_days - 1), today, interval '1 day') as g(ts)
  cross join lateral (select g.ts::date as day) d
  left join public.attendance a
    on a.owner_id = s.owner_id
    and a.student_id = s.id
    and a.day = d.day
  where d.day >= from_day
    and (
      (coalesce(cardinality(s.days), 0) < 7 and extract(dow from d.day)::int = any (s.days))
      or d.day = s.since
      or a.status is not null
      or exists (
        select 1
        from public.homework h2
        where h2.owner_id = s.owner_id
          and h2.student_id = s.id
          and h2.day = d.day
          and exists (
            select 1
            from jsonb_array_elements(coalesce(selected_items, '[]'::jsonb))
              with ordinality as x(e, ord)
            where x.ord <= 5
              and h2.item_id = x.e ->> 'id'
          )
      )
    );

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'start', to_char(lr.period_start, 'YYYY-MM-DD'),
      'end', to_char(lr.period_end, 'YYYY-MM-DD'),
      'attitude', nullif(lr.report_data #>> '{feedback,attitude}', '')::integer,
      'homework', nullif(lr.report_data #>> '{feedback,homework}', '')::integer,
      'understanding', nullif(lr.report_data #>> '{feedback,understanding}', '')
    ) order by lr.period_end desc, lr.updated_at desc
  ), '[]'::jsonb)
    into reports_json
  from public.learning_reports lr
  where lr.owner_id = s.owner_id
    and lr.student_id = s.id
    and lr.period_end >= date_trunc('month', today)::date
    and lr.period_end < (date_trunc('month', today) + interval '1 month')::date;

  return jsonb_build_object(
    'v', 3,
    'r', coalesce(ac.room, ''),
    'n', s.name,
    't', to_char(today, 'YYYY-MM-DD'),
    'i', labels,
    'w', rows_json,
    'q', reports_json
  );
end;
$function$;

grant execute on function public.parent_view(text, integer) to anon, authenticated;
notify pgrst, 'reload schema';
