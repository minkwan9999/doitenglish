-- 두잇출결 주간 학습 리포트와 학부모 전용 링크
-- Supabase SQL Editor에서 한 번 실행한 뒤 리포트 클라우드 동기화와 공유를 사용할 수 있습니다.

create table if not exists public.learning_reports (
  owner_id uuid not null references auth.users (id) on delete cascade,
  id text not null,
  student_id text not null,
  report_date date not null,
  subject text not null default '',
  strength text not null default '',
  needs text not null default '',
  next_plan text not null default '',
  memo text not null default '',
  share_token text,
  period_start date,
  period_end date,
  report_data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  primary key (owner_id, id),
  constraint learning_reports_student_fk
    foreign key (owner_id, student_id)
    references public.students (owner_id, id)
    on delete cascade
);

-- 이전 초안 테이블이 이미 생성된 경우에도 새 리포트 형식으로 확장합니다.
alter table public.learning_reports add column if not exists share_token text;
alter table public.learning_reports add column if not exists period_start date;
alter table public.learning_reports add column if not exists period_end date;
alter table public.learning_reports add column if not exists report_data jsonb not null default '{}'::jsonb;

update public.learning_reports
set period_start = coalesce(period_start, report_date),
    period_end = coalesce(period_end, report_date),
    share_token = coalesce(share_token, replace(gen_random_uuid()::text, '-', '')),
    report_data = case
      when report_data = '{}'::jsonb and (subject <> '' or strength <> '' or needs <> '' or next_plan <> '' or memo <> '')
        then jsonb_build_object(
          'groups', '[]'::jsonb,
          'feedback', jsonb_build_object('attitude', 0, 'homework', 0, 'understanding', '양호', 'comment', concat_ws(E'\n', nullif(subject, ''), nullif(strength, ''), nullif(needs, ''), nullif(memo, ''))),
          'nextSteps', case when next_plan = '' then '[]'::jsonb else jsonb_build_array(next_plan) end
        )
      else report_data
    end;

create unique index if not exists learning_reports_share_token_idx
  on public.learning_reports (share_token) where share_token is not null;
create index if not exists learning_reports_owner_date_idx
  on public.learning_reports (owner_id, period_end desc);

alter table public.learning_reports enable row level security;
revoke all on public.learning_reports from anon;
grant select, insert, update, delete on public.learning_reports to authenticated;

drop policy if exists learning_reports_owner_all on public.learning_reports;
create policy learning_reports_owner_all
  on public.learning_reports for all to authenticated
  using (owner_id = auth.uid())
  with check (owner_id = auth.uid());

-- 학부모 링크는 토큰에 해당하는 리포트 1건만 반환하며 계정·학생 식별 키는 노출하지 않습니다.
create or replace function public.parent_learning_report(p_token text)
returns jsonb
language sql
security definer
set search_path = ''
as $function$
  select pg_catalog.jsonb_build_object(
    'room', coalesce(a.room, ''),
    'student_name', s.name,
    'period_start', lr.period_start,
    'period_end', lr.period_end,
    'payload', lr.report_data
  )
  from public.learning_reports as lr
  join public.students as s on s.owner_id = lr.owner_id and s.id = lr.student_id
  left join public.academies as a on a.owner_id = lr.owner_id
  where p_token is not null and lr.share_token = p_token
  limit 1;
$function$;

revoke all on function public.parent_learning_report(text) from public;
grant execute on function public.parent_learning_report(text) to anon, authenticated;
