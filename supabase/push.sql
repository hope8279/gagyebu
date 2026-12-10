-- 결제 알림 푸시 (가족 폰에 ‘어디서 얼마’ 알림). schema.sql 다음에 한 번 실행해요.
-- SQL Editor → New query → 붙여 넣고 Run. 여러 번 실행해도 괜찮아요.

-- 알림을 받을 기기 (웹앱에서 ‘결제 알림 받기’를 켜면 생겨요)
create table if not exists public.push_subs (
  endpoint text primary key,
  household_id uuid not null references public.households(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  p256dh text not null,
  auth text not null,
  created_at timestamptz not null default now()
);
alter table public.push_subs enable row level security;
-- 표를 직접 읽고 쓰는 건 막고, 아래 함수로만 다뤄요.
revoke all on public.push_subs from anon, authenticated;

-- 이 기기를 알림 받기로 등록 (같은 브라우저를 다른 계정이 쓰면 바꿔요)
create or replace function public.save_push_sub(p_household uuid, p_endpoint text, p_p256dh text, p_auth text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member(p_household) then raise exception 'not_member'; end if;
  delete from push_subs where endpoint = p_endpoint;
  insert into push_subs (endpoint, household_id, user_id, p256dh, auth)
  values (p_endpoint, p_household, auth.uid(), p_p256dh, p_auth);
end $$;

-- 알림 끄기 (내 기기만)
create or replace function public.remove_push_sub(p_endpoint text)
returns void language sql security definer set search_path = public as $$
  delete from push_subs where endpoint = p_endpoint and user_id = auth.uid();
$$;

-- 알림 보낼 곳: 같은 가족 중 나 말고 다른 사람의 기기 + 보내는 사람 이름
create or replace function public.push_targets(p_household uuid)
returns table (endpoint text, p256dh text, auth text, sender text)
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member(p_household) then raise exception 'not_member'; end if;
  return query
    select s.endpoint, s.p256dh, s.auth,
           (select m.display_name from members m where m.household_id = p_household and m.user_id = auth.uid())
    from push_subs s
    where s.household_id = p_household and s.user_id <> auth.uid();
end $$;

-- 더 이상 없는 기기(앱 삭제 등) 정리: 같은 가족만
create or replace function public.drop_push_sub(p_household uuid, p_endpoint text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member(p_household) then raise exception 'not_member'; end if;
  delete from push_subs where household_id = p_household and endpoint = p_endpoint;
end $$;

revoke execute on function public.save_push_sub(uuid, text, text, text) from public, anon;
revoke execute on function public.remove_push_sub(text) from public, anon;
revoke execute on function public.push_targets(uuid) from public, anon;
revoke execute on function public.drop_push_sub(uuid, text) from public, anon;
grant execute on function public.save_push_sub(uuid, text, text, text) to authenticated;
grant execute on function public.remove_push_sub(text) to authenticated;
grant execute on function public.push_targets(uuid) to authenticated;
grant execute on function public.drop_push_sub(uuid, text) to authenticated;
