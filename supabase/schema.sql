-- 나의 가계부: 가족 동기화 서버 설정
-- Supabase 대시보드 → SQL Editor → 새 쿼리에 이 파일 전체를 붙여 넣고 Run 을 누르세요. (한 번만)

create extension if not exists pgcrypto;

-- 가족 가계부
create table if not exists public.households (
  id uuid primary key default gen_random_uuid(),
  name text not null default '우리 집 가계부',
  invite_code text not null unique,
  created_at timestamptz not null default now()
);

-- 가족 구성원
create table if not exists public.members (
  household_id uuid not null references public.households(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  display_name text not null default '',
  joined_at timestamptz not null default now(),
  primary key (household_id, user_id)
);

-- 모든 기록 (거래·계좌·반복·설정). data 에 내용이 JSON 으로 들어가요.
create table if not exists public.records (
  household_id uuid not null references public.households(id) on delete cascade,
  kind text not null check (kind in ('txn', 'account', 'recurring', 'setting')),
  id text not null,
  data jsonb,
  updated_at bigint not null,          -- 기기에서 바꾼 시각(ms): 늦게 바꾼 쪽이 이겨요
  deleted boolean not null default false,
  server_ts timestamptz not null default clock_timestamp(),  -- 서버에 들어온 시각: 받기 기준
  primary key (household_id, kind, id)
);
create index if not exists records_pull on public.records (household_id, server_ts);

-- 나는 이 가족의 구성원인가?
create or replace function public.is_member(hid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from members where household_id = hid and user_id = auth.uid());
$$;

alter table public.households enable row level security;
alter table public.members enable row level security;
alter table public.records enable row level security;

drop policy if exists households_read on public.households;
create policy households_read on public.households for select using (public.is_member(id));

drop policy if exists members_read on public.members;
create policy members_read on public.members for select using (public.is_member(household_id));

drop policy if exists records_read on public.records;
create policy records_read on public.records for select using (public.is_member(household_id));
drop policy if exists records_insert on public.records;
create policy records_insert on public.records for insert with check (public.is_member(household_id));
drop policy if exists records_update on public.records;
create policy records_update on public.records for update using (public.is_member(household_id));

-- 새 가족 가계부 만들기 → {id, name, invite_code}
create or replace function public.create_household(p_name text, p_display_name text) returns json
language plpgsql security definer set search_path = public as $$
declare h households;
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  loop
    begin
      insert into households(name, invite_code)
      values (coalesce(nullif(trim(p_name), ''), '우리 집 가계부'), upper(substr(md5(gen_random_uuid()::text), 1, 6)))
      returning * into h;
      exit;
    exception when unique_violation then
      -- 같은 코드가 이미 있으면 다시 만들어요
    end;
  end loop;
  insert into members(household_id, user_id, display_name) values (h.id, auth.uid(), p_display_name);
  return json_build_object('id', h.id, 'name', h.name, 'invite_code', h.invite_code);
end $$;

-- 초대 코드로 참여
create or replace function public.join_household(p_code text, p_display_name text) returns json
language plpgsql security definer set search_path = public as $$
declare h households;
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  select * into h from households where invite_code = upper(trim(p_code));
  if h.id is null then raise exception 'invite_not_found'; end if;
  insert into members(household_id, user_id, display_name) values (h.id, auth.uid(), p_display_name)
  on conflict (household_id, user_id) do update set display_name = excluded.display_name;
  return json_build_object('id', h.id, 'name', h.name, 'invite_code', h.invite_code);
end $$;

-- 나가기
create or replace function public.leave_household(p_household uuid) returns void
language sql security definer set search_path = public as $$
  delete from members where household_id = p_household and user_id = auth.uid();
$$;

-- 기록 올리기: 서버에 있는 것보다 최신일 때만 바꿔요.
create or replace function public.push_records(p_household uuid, p_rows jsonb) returns void
language plpgsql security invoker set search_path = public as $$
begin
  if not public.is_member(p_household) then raise exception 'not_member'; end if;
  insert into records as r (household_id, kind, id, data, updated_at, deleted)
  select p_household, x->>'kind', x->>'id', x->'data', (x->>'updated_at')::bigint, coalesce((x->>'deleted')::boolean, false)
  from jsonb_array_elements(p_rows) x
  on conflict (household_id, kind, id) do update
    set data = excluded.data, updated_at = excluded.updated_at, deleted = excluded.deleted, server_ts = clock_timestamp()
    where r.updated_at <= excluded.updated_at;
end $$;

grant execute on function public.create_household(text, text) to authenticated;
grant execute on function public.join_household(text, text) to authenticated;
grant execute on function public.leave_household(uuid) to authenticated;
grant execute on function public.push_records(uuid, jsonb) to authenticated;

-- 가족이 바꾸면 바로 알 수 있게 (실시간)
do $$ begin
  alter publication supabase_realtime add table public.records;
exception when duplicate_object then null; end $$;
