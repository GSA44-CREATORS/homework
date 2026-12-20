-- 숙제 페이지 DB 설정 (PyNest Supabase 프로젝트에 별도 테이블로 만듦)
-- 읽기: 누구나 / 추가·수정·삭제: 6자리 비밀번호 확인 함수(hw_save, hw_remove)로만
-- 비밀번호는 이 파일에 적지 말고, 맨 아래 줄을 SQL Editor에서 직접 바꿔 실행
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.hw_items (
  id bigint generated always as identity primary key,
  due date not null,
  subject text not null default '' check (char_length(subject) <= 30),
  title text not null check (char_length(title) between 1 and 120),
  body text not null default '' check (char_length(body) <= 4000),
  link text not null default '' check (char_length(link) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists hw_items_due_idx on public.hw_items (due);
-- 미리 넣어 둔 숙제는 show_from(한국 날짜)부터 보임. 비워 두면 넣은 날부터 보임
alter table public.hw_items add column if not exists show_from date not null default ((now() at time zone 'Asia/Seoul')::date);
alter table public.hw_items enable row level security;
drop policy if exists hw_read on public.hw_items;
create policy hw_read on public.hw_items for select to anon, authenticated
  using (show_from <= (now() at time zone 'Asia/Seoul')::date);
revoke insert, update, delete on public.hw_items from anon, authenticated;
grant select on public.hw_items to anon, authenticated;

create table if not exists public.hw_secret (id int primary key default 1 check (id = 1), pw_hash text not null);
alter table public.hw_secret enable row level security;
revoke all on public.hw_secret from anon, authenticated;

create table if not exists public.hw_fails (at timestamptz not null default now());
alter table public.hw_fails enable row level security;
revoke all on public.hw_fails from anon, authenticated;

-- 비밀번호 확인 (최근 10분 동안 20번 넘게 틀리면 잠금)
create or replace function public.hw_ok(pw text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare h text;
begin
  delete from hw_fails where at < now() - interval '1 day';
  if (select count(*) from hw_fails where at > now() - interval '10 minutes') >= 20 then
    raise exception 'locked';
  end if;
  select pw_hash into h from hw_secret where id = 1;
  if h is not null and h = crypt(coalesce(pw, ''), h) then return true; end if;
  insert into hw_fails default values;
  return false;
end $$;

create or replace function public.hw_save(pw text, p_id bigint, p_due date, p_subject text, p_title text, p_body text, p_link text)
returns bigint language plpgsql security definer set search_path = public as $$
declare nid bigint;
begin
  if not hw_ok(pw) then return -1; end if;   -- 틀린 기록이 남도록 예외 대신 -1
  if p_id is null then
    insert into hw_items (due, subject, title, body, link)
    values (p_due, coalesce(p_subject,''), p_title, coalesce(p_body,''), coalesce(p_link,'')) returning id into nid;
  else
    update hw_items set due = p_due, subject = coalesce(p_subject,''), title = p_title,
      body = coalesce(p_body,''), link = coalesce(p_link,''), updated_at = now()
    where id = p_id returning id into nid;
  end if;
  return nid;
end $$;

create or replace function public.hw_remove(pw text, p_id bigint) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not hw_ok(pw) then return false; end if;
  delete from hw_items where id = p_id;
  return true;
end $$;

revoke all on function public.hw_ok(text) from public;
revoke all on function public.hw_save(text, bigint, date, text, text, text, text) from public;
revoke all on function public.hw_remove(text, bigint) from public;
grant execute on function public.hw_ok(text) to anon, authenticated;
grant execute on function public.hw_save(text, bigint, date, text, text, text, text) to anon, authenticated;
grant execute on function public.hw_remove(text, bigint) to anon, authenticated;

-- 마감 알림(웹 푸시) 구독. 누구나 자기 기기를 등록·해제만 할 수 있고, 목록은 서버 키로만 읽음
create table if not exists public.hw_subs (
  endpoint text primary key check (endpoint ~ '^https://' and char_length(endpoint) <= 1000),
  p256dh text not null check (char_length(p256dh) <= 200),
  auth text not null check (char_length(auth) <= 100),
  created_at timestamptz not null default now()
);
alter table public.hw_subs enable row level security;
revoke all on public.hw_subs from anon, authenticated;

create or replace function public.hw_sub_add(p_endpoint text, p_p256dh text, p_auth text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from hw_subs) >= 3000 then raise exception 'full'; end if;
  insert into hw_subs (endpoint, p256dh, auth) values (p_endpoint, p_p256dh, p_auth)
  on conflict (endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth;
  return true;
end $$;

create or replace function public.hw_sub_del(p_endpoint text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  delete from hw_subs where endpoint = p_endpoint;
  return true;
end $$;

revoke all on function public.hw_sub_add(text, text, text) from public;
revoke all on function public.hw_sub_del(text) from public;
grant execute on function public.hw_sub_add(text, text, text) to anon, authenticated;
grant execute on function public.hw_sub_del(text) to anon, authenticated;

-- 비밀번호 설정 (000000 자리에 6자리 숫자를 넣고 실행)
-- insert into public.hw_secret (id, pw_hash) values (1, extensions.crypt('000000', extensions.gen_salt('bf')))
--   on conflict (id) do update set pw_hash = excluded.pw_hash;
