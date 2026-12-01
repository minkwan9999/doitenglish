-- 학부모 리포트에 표시되는 기간의 출결·숙제 이력과 같은 학생의 저장된 리포트를 반환합니다.
-- 학습/출결/숙제 데이터 행은 수정하지 않고 parent_learning_report 함수만 교체합니다.
create or replace function public.parent_learning_report(p_token text)
returns jsonb
language sql
security definer
set search_path = ''
as $function$
  with report as (
    select lr.*,
      case
        when lr.period_start = lr.period_end then
          lr.period_end - (extract(isodow from lr.period_end)::integer - 1)
        else lr.period_start
      end as display_start,
      case
        when lr.period_start = lr.period_end then
          lr.period_end - (extract(isodow from lr.period_end)::integer - 1) + 6
        else lr.period_end
      end as display_end
    from public.learning_reports as lr
    where p_token is not null and lr.share_token = p_token
    limit 1
  ), student_reports as (
    select lr.*,
      case
        when lr.period_start = lr.period_end then
          lr.period_end - (extract(isodow from lr.period_end)::integer - 1)
        else lr.period_start
      end as display_start,
      case
        when lr.period_start = lr.period_end then
          lr.period_end - (extract(isodow from lr.period_end)::integer - 1) + 6
        else lr.period_end
      end as display_end
    from public.learning_reports as lr
    join report as anchor on anchor.owner_id = lr.owner_id and anchor.student_id = lr.student_id
  )
  select pg_catalog.jsonb_build_object(
    'room', coalesce(a.room, ''),
    'student_name', s.name,
    'period_start', report.period_start,
    'period_end', report.period_end,
    'attendance_records', coalesce((
      select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object('date', pg_catalog.to_char(att.day, 'YYYY-MM-DD'), 'status', att.status)
        order by att.day
      )
      from public.attendance as att
      where att.owner_id = report.owner_id
        and att.student_id = report.student_id
        and att.day between report.display_start and report.display_end
        and att.status in ('p', 'l')
    ), '[]'::jsonb),
    'attendance_history', coalesce((
      select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object('date', pg_catalog.to_char(att.day, 'YYYY-MM-DD'), 'status', att.status)
        order by att.day
      )
      from public.attendance as att
      where att.owner_id = report.owner_id
        and att.student_id = report.student_id
        and att.day <= report.display_end
        and att.status in ('p', 'l', 'a')
    ), '[]'::jsonb),
    'homework_history', coalesce((
      select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'date', pg_catalog.to_char(hw.day, 'YYYY-MM-DD'),
          'item_id', hw.item_id,
          'status', hw.status
        ) order by hw.day, hw.item_id
      )
      from public.homework as hw
      where hw.owner_id = report.owner_id
        and hw.student_id = report.student_id
        and hw.day <= report.display_end
        and hw.status in ('d', 'h', 'n')
    ), '[]'::jsonb),
    'payload', report.report_data,
    'reports', coalesce((
      select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'period_start', sibling.period_start,
          'period_end', sibling.period_end,
          'payload', sibling.report_data,
          'is_current', sibling.id = report.id,
          'attendance_records', coalesce((
            select pg_catalog.jsonb_agg(
              pg_catalog.jsonb_build_object('date', pg_catalog.to_char(att.day, 'YYYY-MM-DD'), 'status', att.status)
              order by att.day
            )
            from public.attendance as att
            where att.owner_id = sibling.owner_id
              and att.student_id = sibling.student_id
              and att.day between sibling.display_start and sibling.display_end
              and att.status in ('p', 'l')
          ), '[]'::jsonb),
          'attendance_history', coalesce((
            select pg_catalog.jsonb_agg(
              pg_catalog.jsonb_build_object('date', pg_catalog.to_char(att.day, 'YYYY-MM-DD'), 'status', att.status)
              order by att.day
            )
            from public.attendance as att
            where att.owner_id = sibling.owner_id
              and att.student_id = sibling.student_id
              and att.day <= sibling.display_end
              and att.status in ('p', 'l', 'a')
          ), '[]'::jsonb),
          'homework_history', coalesce((
            select pg_catalog.jsonb_agg(
              pg_catalog.jsonb_build_object(
                'date', pg_catalog.to_char(hw.day, 'YYYY-MM-DD'),
                'item_id', hw.item_id,
                'status', hw.status
              ) order by hw.day, hw.item_id
            )
            from public.homework as hw
            where hw.owner_id = sibling.owner_id
              and hw.student_id = sibling.student_id
              and hw.day <= sibling.display_end
              and hw.status in ('d', 'h', 'n')
          ), '[]'::jsonb)
        ) order by sibling.period_end desc, sibling.updated_at desc
      )
      from student_reports as sibling
    ), '[]'::jsonb)
  )
  from report
  join public.students as s on s.owner_id = report.owner_id and s.id = report.student_id
  left join public.academies as a on a.owner_id = report.owner_id;
$function$;

revoke all on function public.parent_learning_report(text) from public;
grant execute on function public.parent_learning_report(text) to anon, authenticated;
