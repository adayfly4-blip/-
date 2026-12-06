-- =========================================================
-- 피지오모션 예약앱 · Supabase 설정 (한 번만 실행)
-- Supabase 대시보드 → SQL Editor → New query → 전체 붙여넣기 → Run
-- 여러 번 실행해도 안전해요.
-- =========================================================

-- 1) 데이터 테이블: 앱의 모든 데이터를 "경로(path) + 내용(data)"으로 저장
create table if not exists public.docs (
  path text primary key,
  col text generated always as (regexp_replace(path, '/[^/]+$', '')) stored,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
create index if not exists docs_col_idx on public.docs (col);

-- 2) 관리자(원장·강사) 목록
create table if not exists public.staff (
  user_id uuid primary key references auth.users (id) on delete cascade,
  name text,
  is_owner boolean not null default false,
  created_at timestamptz not null default now()
);

alter table public.docs enable row level security;
alter table public.staff enable row level security;
revoke all on public.staff from anon, authenticated;

-- 3) 권한 확인 함수
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from staff where user_id = auth.uid());
$$;

create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from staff where user_id = auth.uid() and is_owner);
$$;

create or replace function public.my_member_ids() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(split_part(path, '/', 2)), '{}')
  from docs where col = 'members' and data->>'userId' = auth.uid()::text;
$$;

create or replace function public.am_admin() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('admin', is_admin(), 'owner', is_owner(), 'any_admin', exists (select 1 from staff));
$$;

-- 4) 원장 계정 지정 (관리자가 아무도 없을 때 딱 한 번)
create or replace function public.claim_owner(p_name text default '원장') returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  lock table staff in exclusive mode;
  if exists (select 1 from staff) then return false; end if;
  insert into staff (user_id, name, is_owner) values (auth.uid(), p_name, true);
  return true;
end $$;

-- 5) 강사 관리자 추가·해제 (원장만)
create or replace function public.add_staff(p_uid uuid, p_name text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'not_allowed'; end if;
  insert into staff (user_id, name) values (p_uid, p_name)
  on conflict (user_id) do update set name = excluded.name;
end $$;

create or replace function public.remove_staff(p_uid uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'not_allowed'; end if;
  delete from staff where user_id = p_uid and not is_owner;
end $$;

-- 6) 회원 가입 시 회원 정보 만들기 (센터에 먼저 등록된 같은 번호가 있으면 연결)
create or replace function public.link_member(p_phone text, p_name text) returns text
language plpgsql security definer set search_path = public as $$
declare
  uid text := auth.uid()::text;
  v_path text;
  v_phone text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');
begin
  if uid is null then raise exception 'not_signed_in'; end if;
  select path into v_path from docs where col = 'members' and data->>'userId' = uid limit 1;
  if v_path is not null then return split_part(v_path, '/', 2); end if;
  if length(v_phone) >= 10 then
    select path into v_path from docs
    where col = 'members' and regexp_replace(coalesce(data->>'phone', ''), '\D', '', 'g') = v_phone
      and coalesce(data->>'userId', '') = ''
    limit 1;
    if v_path is not null then
      update docs set data = data || jsonb_build_object('userId', uid), updated_at = now() where path = v_path;
      return split_part(v_path, '/', 2);
    end if;
  end if;
  insert into docs (path, data) values ('members/' || uid, jsonb_build_object(
    'name', coalesce(nullif(p_name, ''), '회원'), 'phone', v_phone, 'userId', uid,
    'createdAt', (extract(epoch from now()) * 1000)::bigint));
  return uid;
end $$;

-- 7) 회원 예약 취소 (취소 마감 시간·취소 가능 횟수를 서버에서 확인)
create or replace function public.cancel_booking(p_path text) returns text
language plpgsql security definer set search_path = public as $$
declare
  b jsonb; s jsonb; p jsonb; hrs numeric; starts timestamptz;
begin
  select data into b from docs where path = p_path and col = 'bookings';
  if b is null then raise exception 'not_found'; end if;
  if is_admin() then delete from docs where path = p_path; return 'ok'; end if;
  if not ((b->>'memberId') = any (my_member_ids())) then raise exception 'not_allowed'; end if;
  select data into s from docs where path = 'settings/main';
  hrs := coalesce((s->>'cancelHours')::numeric, 24);
  starts := ((b->>'date') || ' ' || (b->>'time'))::timestamp at time zone 'Asia/Seoul';
  if starts - now() <= hrs * interval '1 hour' then raise exception 'deadline'; end if;
  if coalesce(b->>'passId', '') <> '' then
    select data into p from docs where path = 'passes/' || (b->>'passId');
    if p is not null and coalesce(p->>'cancelLimit', '') <> ''
       and coalesce((p->>'cancels')::int, 0) >= (p->>'cancelLimit')::int then
      raise exception 'limit';
    end if;
    update docs set data = jsonb_set(data, '{cancels}', to_jsonb(coalesce((data->>'cancels')::int, 0) + 1)), updated_at = now()
    where path = 'passes/' || (b->>'passId');
  end if;
  delete from docs where path = p_path;
  return 'ok';
end $$;

-- 8) 보안 규칙: 누가 무엇을 보고 바꿀 수 있는지
drop policy if exists docs_read on public.docs;
drop policy if exists docs_insert on public.docs;
drop policy if exists docs_update on public.docs;
drop policy if exists docs_delete on public.docs;

create policy docs_read on public.docs for select to authenticated using (
  case
    when col in ('settings', 'instructors', 'notices', 'bookings') then true
    when col = 'members' then is_admin() or data->>'userId' = auth.uid()::text
    when col = 'passes' then is_admin() or data->>'memberId' = any (my_member_ids())
    when col = 'notifications' then is_admin() or data->>'to' = 'all' or data->>'to' = any (my_member_ids())
    when col = 'staffRequests' then is_admin() or path = 'staffRequests/' || auth.uid()::text
    else is_admin()   -- sales(매출), assessments(체형 평가) 등은 관리자만
  end
);

create policy docs_insert on public.docs for insert to authenticated with check (
  is_admin()
  or (col = 'bookings' and data->>'memberId' = any (my_member_ids()) and data->>'status' = 'booked')
  or (col = 'notifications' and data->>'to' = 'admin')
  or (col = 'staffRequests' and path = 'staffRequests/' || auth.uid()::text)
);

create policy docs_update on public.docs for update to authenticated
  using (is_admin() or (col = 'members' and data->>'userId' = auth.uid()::text))
  with check (is_admin() or (col = 'members' and data->>'userId' = auth.uid()::text));

create policy docs_delete on public.docs for delete to authenticated using (is_admin());

-- 9) 앱에서 쓰는 권한 부여
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.docs to authenticated;
revoke all on public.docs from anon;
grant execute on function public.is_admin(), public.is_owner(), public.my_member_ids(), public.am_admin(),
  public.claim_owner(text), public.add_staff(uuid, text), public.remove_staff(uuid),
  public.link_member(text, text), public.cancel_booking(text) to authenticated;

-- 10) 실시간 반영 (다른 사람이 예약하면 바로 화면에 보이게)
do $$ begin
  alter publication supabase_realtime add table public.docs;
exception when duplicate_object then null; when undefined_object then null;
end $$;

-- 11) 체형 사진 저장소 (비공개, 관리자만)
insert into storage.buckets (id, name, public) values ('photos', 'photos', false)
on conflict (id) do nothing;
drop policy if exists photos_admin_all on storage.objects;
create policy photos_admin_all on storage.objects for all to authenticated
  using (bucket_id = 'photos' and public.is_admin())
  with check (bucket_id = 'photos' and public.is_admin());

-- 12) 기본 설정
insert into public.docs (path, data) values ('settings/main', '{"centerName":"피지오모션"}'::jsonb)
on conflict (path) do nothing;
