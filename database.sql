-- 75 Soft Together: gør databasen færdig. Sletter ingen data og kan køres igen.
begin;

-- Startdato, så appen selv ved, hvilken dag I er nået til.
alter table public.challenge_groups add column if not exists start_date date not null
  default ((now() at time zone 'Europe/Copenhagen')::date);
-- Lille dagbog til hver dag.
alter table public.daily_checkins add column if not exists note text not null default ''
  check (char_length(note) <= 500);

-- Hilsner mellem jer, højst én pr. dag fra hver.
create table if not exists public.cheers (
  group_id uuid not null,
  from_user uuid not null,
  to_user uuid not null,
  day integer not null check (day between 1 and 75),
  kind text not null check (kind in ('godt','kom')),
  primary key (group_id, from_user, day),
  check (from_user <> to_user),
  foreign key (group_id, from_user) references public.challenge_members (group_id, user_id) on delete cascade,
  foreign key (group_id, to_user) references public.challenge_members (group_id, user_id) on delete cascade
);
alter table public.cheers enable row level security;
drop policy if exists "Members can view cheers" on public.cheers;
create policy "Members can view cheers" on public.cheers for select to authenticated
  using (public.is_challenge_member(group_id));
drop policy if exists "Users can send cheers" on public.cheers;
create policy "Users can send cheers" on public.cheers for insert to authenticated
  with check (from_user = auth.uid() and public.is_challenge_member(group_id));
drop policy if exists "Users can change own cheers" on public.cheers;
create policy "Users can change own cheers" on public.cheers for update to authenticated
  using (from_user = auth.uid()) with check (from_user = auth.uid() and public.is_challenge_member(group_id));
drop policy if exists "Members can change start date" on public.challenge_groups;
create policy "Members can change start date" on public.challenge_groups for update to authenticated
  using (public.is_challenge_member(id)) with check (public.is_challenge_member(id));

-- Højst to på holdet, og man kan kun være på ét hold.
create or replace function public.join_challenge(p_invite_code text, p_display_name text) returns json
language plpgsql security definer set search_path to '' as $$
declare found_group public.challenge_groups;
begin
  if auth.uid() is null then raise exception 'Du skal være logget ind'; end if;
  select * into found_group from public.challenge_groups
    where invite_code = upper(trim(p_invite_code)) for update;
  if not found then raise exception 'Invitationskoden findes ikke'; end if;
  if exists (select 1 from public.challenge_members where user_id = auth.uid() and group_id <> found_group.id) then
    raise exception 'Du er allerede med i en anden challenge';
  end if;
  if not exists (select 1 from public.challenge_members where user_id = auth.uid() and group_id = found_group.id)
     and (select count(*) from public.challenge_members where group_id = found_group.id) >= 2 then
    raise exception 'Der er allerede to med i den challenge';
  end if;
  insert into public.challenge_members (group_id, user_id, display_name)
    values (found_group.id, auth.uid(), p_display_name) on conflict (group_id, user_id) do nothing;
  return json_build_object('group_id', found_group.id);
end $$;

-- De manglende rettigheder. Reglerne ovenfor afgør stadig, hvilke rækker man kan se og ændre.
revoke all on public.challenge_groups, public.challenge_members, public.daily_checkins, public.cheers from anon, authenticated;
grant select on public.challenge_groups, public.challenge_members, public.daily_checkins, public.cheers to authenticated;
grant update (start_date) on public.challenge_groups to authenticated;
grant insert, update on public.daily_checkins, public.cheers to authenticated;
commit;
