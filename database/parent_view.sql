-- 학부모 출결 링크(#s=)가 호출하는 기존 parent_view(text, integer) 함수를 수정합니다.
-- academies.items의 앞 5개만 반환하고, 나머지 구형 숙제 기록은 삭제하지 않습니다.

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

  select coalesce(jsonb_agg(x.e ->> 'label' order by x.ord), '[]'::jsonb)
    into labels
  from jsonb_array_elements(coalesce(ac.items, '[]'::jsonb))
    with ordinality as x(e, ord)
  where x.ord <= 5;

  select coalesce(jsonb_agg(
    jsonb_build_array(
      to_char(d.day, 'YYYY-MM-DD'),
      coalesce(a.status, ''),
      (
        select coalesce(string_agg(coalesce(h.status, '-'), '' order by x.ord), '')
        from jsonb_array_elements(coalesce(ac.items, '[]'::jsonb))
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
            from jsonb_array_elements(coalesce(ac.items, '[]'::jsonb))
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
-- Remove the text-only overload introduced during troubleshooting so #s RPC resolves unambiguously.
drop function if exists public.parent_view(text);
notify pgrst, 'reload schema';
