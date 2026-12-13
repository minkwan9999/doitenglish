-- 로그인한 선생님 계정의 앱 방문 세션과 활성 사용 시간을 집계합니다.
-- 학생 기록, IP 주소, 기기 식별 정보는 저장하지 않습니다.

create table if not exists public.app_usage_sessions (
  owner_id uuid not null references auth.users (id) on delete cascade,
  session_id uuid not null,
  started_at timestamptz not null,
  last_seen_at timestamptz not null,
  ended_at timestamptz,
  duration_seconds integer not null default 0 check (duration_seconds >= 0 and duration_seconds <= 86400),
  page_counts jsonb not null default '{}'::jsonb check (jsonb_typeof(page_counts) = 'object'),
  primary key (owner_id, session_id)
);

create index if not exists app_usage_sessions_owner_started_idx
  on public.app_usage_sessions (owner_id, started_at desc);

alter table public.app_usage_sessions enable row level security;
revoke all on public.app_usage_sessions from anon, authenticated;

-- 계정은 기록을 직접 읽지 못하고, 아래 두 제한된 함수만 호출합니다.
create or replace function public.record_usage_session(
  p_session_id uuid,
  p_started_at timestamptz,
  p_last_seen_at timestamptz,
  p_duration_seconds integer,
  p_page_counts jsonb,
  p_ended boolean default false
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_owner_id uuid := auth.uid();
  v_pages jsonb;
begin
  if v_owner_id is null then
    raise exception 'login_required';
  end if;
  if p_session_id is null or p_started_at is null or p_last_seen_at is null then
    raise exception 'invalid_usage_session';
  end if;

  select coalesce(jsonb_object_agg(e.key, least(100000, greatest(0, e.value::integer))), '{}'::jsonb)
    into v_pages
  from jsonb_each_text(case when jsonb_typeof(p_page_counts) = 'object' then p_page_counts else '{}'::jsonb end) as e
  where e.key in ('today', 'stats', 'reports', 'settings', 'admin');

  insert into public.app_usage_sessions (
    owner_id, session_id, started_at, last_seen_at, ended_at, duration_seconds, page_counts
  ) values (
    v_owner_id,
    p_session_id,
    p_started_at,
    p_last_seen_at,
    case when p_ended then p_last_seen_at else null end,
    least(86400, greatest(0, coalesce(p_duration_seconds, 0))),
    v_pages
  )
  on conflict (owner_id, session_id) do update set
    started_at = least(public.app_usage_sessions.started_at, excluded.started_at),
    last_seen_at = greatest(public.app_usage_sessions.last_seen_at, excluded.last_seen_at),
    ended_at = excluded.ended_at,
    duration_seconds = greatest(public.app_usage_sessions.duration_seconds, excluded.duration_seconds),
    page_counts = (
      select coalesce(jsonb_object_agg(keys.key, to_jsonb(greatest(
        coalesce((public.app_usage_sessions.page_counts ->> keys.key)::integer, 0),
        coalesce((excluded.page_counts ->> keys.key)::integer, 0)
      ))), '{}'::jsonb)
      from (select jsonb_object_keys(public.app_usage_sessions.page_counts || excluded.page_counts) as key) as keys
    );
end;
$function$;

revoke all on function public.record_usage_session(uuid, timestamptz, timestamptz, integer, jsonb, boolean) from public, anon;
grant execute on function public.record_usage_session(uuid, timestamptz, timestamptz, integer, jsonb, boolean) to authenticated;

create or replace function public.admin_usage_summary(p_days integer default 30)
returns table (
  user_email text,
  visits bigint,
  active_days bigint,
  duration_seconds bigint,
  last_seen_at timestamptz,
  page_counts jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'forbidden';
  end if;

  return query
  with period_sessions as (
    select s.owner_id, s.started_at, s.last_seen_at, s.duration_seconds, s.page_counts
    from public.app_usage_sessions as s
    where p_days is null
       or s.started_at >= now() - pg_catalog.make_interval(days => least(3650, greatest(1, p_days)))
  )
  select u.email::text,
         count(*)::bigint,
         count(distinct (ps.started_at at time zone 'Asia/Seoul')::date)::bigint,
         coalesce(sum(ps.duration_seconds), 0)::bigint,
         max(ps.last_seen_at),
         coalesce((
           select jsonb_object_agg(page_totals.key, page_totals.total)
           from (
             select page.key, sum(page.value::integer)::bigint as total
             from period_sessions as detail
             cross join lateral jsonb_each_text(detail.page_counts) as page
             where detail.owner_id = ps.owner_id
             group by page.key
           ) as page_totals
         ), '{}'::jsonb)
  from period_sessions as ps
  join auth.users as u on u.id = ps.owner_id
  group by u.id, u.email
  order by max(ps.last_seen_at) desc;
end;
$function$;

revoke all on function public.admin_usage_summary(integer) from public, anon;
grant execute on function public.admin_usage_summary(integer) to authenticated;
