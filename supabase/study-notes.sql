-- 讀書會紀錄（study-notes.html）的 Supabase 設定
-- 用法：Supabase Dashboard → SQL Editor → 貼上整份執行一次。
-- 執行後到最下面的 insert 加入讀書會成員的 Email，只有名單上的人看得到、寫得了紀錄。

-- 成員名單：只有在名單上的 Email 能讀寫
create table if not exists public.study_members (
  email text primary key,
  display_name text not null
);

-- 紀錄：每則屬於某一次聚會（session），作者只能改、刪自己的
create table if not exists public.study_notes (
  id uuid primary key default gen_random_uuid(),
  session text not null,
  kind text not null default 'note' check (kind in ('summary', 'note', 'question')),
  content_html text not null check (length(content_html) <= 200000),
  author_id uuid not null default auth.uid(),
  author_name text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists study_notes_session_idx on public.study_notes (session, created_at);

-- 目前登入的人是否在名單上
create or replace function public.is_study_member() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.study_members
    where lower(email) = lower(auth.jwt() ->> 'email')
  );
$$;

-- 作者欄位由資料庫填，前端無法冒名；更新時作者與建立時間不能改
create or replace function public.study_notes_set_author() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.author_id := auth.uid();
    new.author_name := coalesce(
      (select display_name from public.study_members where lower(email) = lower(auth.jwt() ->> 'email')),
      auth.jwt() ->> 'email'
    );
    new.created_at := now();
  else
    new.author_id := old.author_id;
    new.author_name := old.author_name;
    new.created_at := old.created_at;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists study_notes_author on public.study_notes;
create trigger study_notes_author
  before insert or update on public.study_notes
  for each row execute function public.study_notes_set_author();

-- Row Level Security：未登入（anon）完全碰不到；登入但不在名單上也讀不到
alter table public.study_members enable row level security;
alter table public.study_notes enable row level security;
revoke all on public.study_members, public.study_notes from anon;

drop policy if exists "members read members" on public.study_members;
create policy "members read members" on public.study_members
  for select to authenticated using (public.is_study_member());

drop policy if exists "members read notes" on public.study_notes;
create policy "members read notes" on public.study_notes
  for select to authenticated using (public.is_study_member());

drop policy if exists "members add notes" on public.study_notes;
create policy "members add notes" on public.study_notes
  for insert to authenticated with check (public.is_study_member());

drop policy if exists "authors edit own notes" on public.study_notes;
create policy "authors edit own notes" on public.study_notes
  for update to authenticated
  using (author_id = auth.uid() and public.is_study_member())
  with check (author_id = auth.uid());

drop policy if exists "authors delete own notes" on public.study_notes;
create policy "authors delete own notes" on public.study_notes
  for delete to authenticated using (author_id = auth.uid());

-- 即時更新：別人新增或修改紀錄時，頁面會自動刷新
alter publication supabase_realtime add table public.study_notes;

-- 加入成員（改成實際的 Email 與顯示名稱，之後有新成員再執行一次 insert）
-- insert into public.study_members (email, display_name) values
--   ('someone@example.com', '小明'),
--   ('another@example.com', '小華');
