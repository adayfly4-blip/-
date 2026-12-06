-- =========================================================
-- 피지오모션 예약앱 · 푸시 알림 설정 (supabase-setup.sql 다음에 한 번 실행)
-- 먼저 Edge Function "push"(push-function.ts)를 배포하고 JWT 확인을 끈 뒤 실행하세요.
-- =========================================================

-- 1) 알림 발송용 키 (서버 함수만 읽음)
create table if not exists public.push_keys (
  id int primary key,
  public_key text not null,
  private_key text not null
);
alter table public.push_keys enable row level security;
revoke all on public.push_keys from anon, authenticated;

-- 2) 휴대폰별 알림 구독 정보
create table if not exists public.push_subs (
  endpoint text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  sub jsonb not null,
  created_at timestamptz not null default now()
);
create index if not exists push_subs_user_idx on public.push_subs (user_id);
alter table public.push_subs enable row level security;
drop policy if exists push_subs_own on public.push_subs;
create policy push_subs_own on public.push_subs for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
revoke all on public.push_subs from anon;
grant select, insert, update, delete on public.push_subs to authenticated;

-- 3) 서버 함수가 쓰는 권한
grant all on public.docs, public.staff, public.push_keys, public.push_subs to service_role;

-- 4) 매일 저녁 8시(한국 시간)에 내일 수업 알림 보내기
create extension if not exists pg_net;
create extension if not exists pg_cron;
select cron.unschedule(jobid) from cron.job where jobname = 'pm-reminders';
select cron.schedule('pm-reminders', '0 11 * * *', $$
  select net.http_post(
    url := 'https://featvlyxrzfhuytmovgq.supabase.co/functions/v1/push',
    body := '{"action":"reminders"}'::jsonb,
    headers := '{"Content-Type":"application/json"}'::jsonb
  );
$$);
