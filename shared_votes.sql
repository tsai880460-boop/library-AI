-- AI 與人：選用的 Supabase 共享匿名投票後端
-- 建議在專用的新 Supabase 專案執行。不要使用 service_role key 在瀏覽器。
-- 僅公開統計與投票 RPC，不公開原始票數或訪客 ID。
begin;
create schema if not exists ai_exhibit_private;
revoke all on schema ai_exhibit_private from public, anon, authenticated;
create table if not exists ai_exhibit_private.questions (
  question text primary key,
  option_count integer not null check (option_count between 2 and 30),
  selections integer not null check (selections between 1 and option_count)
);
insert into ai_exhibit_private.questions(question, option_count, selections) values
  ('s3q1',3,1),('s3q2',3,1),('s3q3',3,1),('s3q4',3,1),('s3q5',3,1),('s3q6',3,1),
  ('s6q1',3,1),('s6q2',3,1),('s6q3',3,1),('s6q4',3,1),('s6q5',3,1),('s6q6',3,1),('s6q7',3,1),('s6q8',3,1),
  ('s7q1',4,1),('s7q2',3,1),('s7q3',3,1),('s7q4',3,1),('s7q5',3,1),('s7q6',4,1),
  ('values',10,3)
on conflict (question) do update set option_count=excluded.option_count,selections=excluded.selections;
create table if not exists ai_exhibit_private.ballots (
  question text not null references ai_exhibit_private.questions(question),
  voter uuid not null,
  choices integer[] not null,
  primary key(question,voter)
);
alter table ai_exhibit_private.questions enable row level security;
alter table ai_exhibit_private.ballots enable row level security;
revoke all on all tables in schema ai_exhibit_private from public, anon, authenticated;

create or replace function public.exhibit_results(p_question text)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, ai_exhibit_private
as $$
declare
  num integer;
  participants bigint;
  cnts jsonb;
begin
  select option_count into num from ai_exhibit_private.questions where question = p_question;
  if num is null then raise exception 'Unknown question'; end if;
  select count(*) into participants from ai_exhibit_private.ballots where question = p_question;
  select jsonb_agg(t.cnt order by t.i) into cnts
  from (
    select i, (select count(*) from ai_exhibit_private.ballots b
      where b.question=p_question and i=any(b.choices)) as cnt
    from generate_series(0,num-1) as gs(i)
  ) t;
  return jsonb_build_object('total', participants, 'counts', cnts);
end;
$$;

create or replace function public.exhibit_vote(p_question text, p_voter uuid, p_choices integer[])
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog, ai_exhibit_private
as $$
declare
  num integer;
  need integer;
begin
  select option_count, selections into num, need
  from ai_exhibit_private.questions where question=p_question;
  if num is null or p_voter is null or p_choices is null or cardinality(p_choices)<>need then
    raise exception 'Invalid vote';
  end if;
  if exists(select 1 from unnest(p_choices) as c(i) where i is null or i<0 or i>=num)
    or (select count(distinct i) from unnest(p_choices) as c(i))<>need then
    raise exception 'Invalid choices';
  end if;
  insert into ai_exhibit_private.ballots(question,voter,choices)
  values (p_question,p_voter,p_choices)
  on conflict(question,voter) do update set choices=excluded.choices;
  return public.exhibit_results(p_question);
end;
$$;

revoke all on function public.exhibit_results(text) from public, anon, authenticated;
revoke all on function public.exhibit_vote(text,uuid,integer[]) from public, anon, authenticated;
grant execute on function public.exhibit_results(text) to anon, authenticated;
grant execute on function public.exhibit_vote(text,uuid,integer[]) to anon, authenticated;
commit;
-- 管理端查看統計（例）：select public.exhibit_results('s3q1');
-- 正式展覽前可在 SQL Editor 清空測試資料（此操作會刪除全部票數）：
-- truncate table ai_exhibit_private.ballots;
