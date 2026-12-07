create type public.workspace_role as enum ('admin', 'member');

create table public.workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) > 0),
  environment text not null default 'qa'
    check (environment in ('qa', 'staging', 'prod')),
  created_at timestamptz not null default now()
);

create table public.workspace_members (
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  role public.workspace_role not null default 'member',
  created_at timestamptz not null default now(),
  primary key (workspace_id, user_id)
);

create index workspace_members_user_id_idx
  on public.workspace_members (user_id);

create or replace function public.is_workspace_member(p_workspace_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.workspace_members as wm
    where wm.workspace_id = p_workspace_id
      and wm.user_id = (select auth.uid())
  );
$$;

create or replace function public.is_workspace_admin(p_workspace_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.workspace_members as wm
    where wm.workspace_id = p_workspace_id
      and wm.user_id = (select auth.uid())
      and wm.role = 'admin'
  );
$$;

create or replace function public.create_workspace(
  p_name text,
  p_environment text default 'qa'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_workspace_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication is required to create a workspace'
      using errcode = '42501';
  end if;

  if p_name is null or char_length(btrim(p_name)) = 0 then
    raise exception 'Workspace name cannot be empty'
      using errcode = '22023';
  end if;

  insert into public.workspaces (name, environment)
  values (btrim(p_name), p_environment)
  returning id into v_workspace_id;

  insert into public.workspace_members (workspace_id, user_id, role)
  values (v_workspace_id, v_user_id, 'admin');

  return v_workspace_id;
end;
$$;

create or replace function public.prevent_last_workspace_admin_removal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.role = 'admin'
     and (tg_op = 'DELETE' or new.role is distinct from old.role)
     and not exists (
       select 1
       from public.workspace_members as wm
       where wm.workspace_id = old.workspace_id
         and wm.user_id <> old.user_id
         and wm.role = 'admin'
     )
  then
    raise exception 'A workspace must retain at least one admin'
      using errcode = '23514';
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;

  return new;
end;
$$;

create trigger workspace_members_preserve_admin
before update or delete on public.workspace_members
for each row
execute function public.prevent_last_workspace_admin_removal();

alter table public.workspaces enable row level security;
alter table public.workspace_members enable row level security;

create policy "Workspace members can view their workspaces"
on public.workspaces
for select
to authenticated
using (public.is_workspace_member(id));

create policy "Workspace admins can update their workspaces"
on public.workspaces
for update
to authenticated
using (public.is_workspace_admin(id))
with check (public.is_workspace_admin(id));

create policy "Workspace members can view membership"
on public.workspace_members
for select
to authenticated
using (public.is_workspace_member(workspace_id));

create policy "Workspace admins can add members"
on public.workspace_members
for insert
to authenticated
with check (public.is_workspace_admin(workspace_id));

create policy "Workspace admins can update member roles"
on public.workspace_members
for update
to authenticated
using (public.is_workspace_admin(workspace_id))
with check (public.is_workspace_admin(workspace_id));

create policy "Workspace admins can remove members"
on public.workspace_members
for delete
to authenticated
using (public.is_workspace_admin(workspace_id));

revoke all on table public.workspaces from public, anon, authenticated;
revoke all on table public.workspace_members from public, anon, authenticated;
grant select on table public.workspaces to authenticated;
grant update (name, environment) on table public.workspaces to authenticated;
grant select, insert, delete on table public.workspace_members to authenticated;
grant update (role) on table public.workspace_members to authenticated;

revoke all on type public.workspace_role from public, anon, authenticated;
grant usage on type public.workspace_role to authenticated;

revoke all on function public.is_workspace_member(uuid) from public, anon;
revoke all on function public.is_workspace_admin(uuid) from public, anon;
revoke all on function public.create_workspace(text, text) from public, anon;
grant execute on function public.is_workspace_member(uuid) to authenticated;
grant execute on function public.is_workspace_admin(uuid) to authenticated;
grant execute on function public.create_workspace(text, text) to authenticated;