-- =====================================================================
-- Cinéquête — configuration de la base Supabase
-- À coller dans Supabase > SQL Editor, puis cliquer sur "Run".
-- Le script peut être relancé sans risque (il ne supprime aucune donnée).
-- =====================================================================

-- 1) Progression de chaque utilisateur (liste, films vus, quêtes suivies…)
create table if not exists public.user_state (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  data       jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.user_state enable row level security;

drop policy if exists "lecture de sa propre progression" on public.user_state;
create policy "lecture de sa propre progression" on public.user_state
  for select to authenticated using (user_id = auth.uid());
drop policy if exists "création de sa propre progression" on public.user_state;
create policy "création de sa propre progression" on public.user_state
  for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "mise à jour de sa propre progression" on public.user_state;
create policy "mise à jour de sa propre progression" on public.user_state
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- 2) Propositions de quêtes (chacun écrit les siennes, personne ne les lit depuis le site)
create table if not exists public.suggestions (
  id         bigint generated always as identity primary key,
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  type       text not null check (char_length(type) <= 60),
  name       text not null check (char_length(name) between 1 and 80),
  note       text not null default '' check (char_length(note) <= 500),
  created_at timestamptz not null default now()
);
alter table public.suggestions enable row level security;
drop policy if exists "envoyer une proposition" on public.suggestions;
create policy "envoyer une proposition" on public.suggestions
  for insert to authenticated with check (user_id = auth.uid());

-- 3) Films ajoutés hors catalogue : une seule contribution par film et par utilisateur
create table if not exists public.ajouts (
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title_norm text not null check (char_length(title_norm) between 1 and 160),
  title      text not null check (char_length(title) <= 120),
  year       text not null default '' check (char_length(year) <= 4),
  created_at timestamptz not null default now(),
  primary key (user_id, title_norm)
);
alter table public.ajouts enable row level security;
drop policy if exists "ajouter ses films" on public.ajouts;
create policy "ajouter ses films" on public.ajouts
  for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "voir ses films ajoutés" on public.ajouts;
create policy "voir ses films ajoutés" on public.ajouts
  for select to authenticated using (user_id = auth.uid());

-- 4) Administrateurs (toi) : ajoute ton identifiant après ta première inscription
create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);
alter table public.admins enable row level security;
-- aucune règle : la table n'est lisible et modifiable que depuis le tableau de bord Supabase

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

-- Classement des films ajoutés (réservé aux administrateurs)
create or replace function public.classement_ajouts()
returns table (titre text, annee text, utilisateurs bigint, total_contributeurs bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'réservé aux administrateurs';
  end if;
  return query
    select (array_agg(a.title order by a.created_at))[1],
           max(a.year),
           count(*)::bigint,
           (select count(distinct user_id) from public.ajouts)::bigint
    from public.ajouts a
    group by a.title_norm
    order by count(*) desc
    limit 50;
end $$;

-- 5) Suppression de compte par l'utilisateur lui-même (RGPD)
create or replace function public.supprimer_mon_compte()
returns void language plpgsql security definer set search_path = public, auth as $$
begin
  delete from auth.users where id = auth.uid();
end $$;

revoke all on function public.classement_ajouts() from public, anon;
revoke all on function public.supprimer_mon_compte() from public, anon;
revoke all on function public.is_admin() from public, anon;
grant execute on function public.classement_ajouts() to authenticated;
grant execute on function public.supprimer_mon_compte() to authenticated;
grant execute on function public.is_admin() to authenticated;
