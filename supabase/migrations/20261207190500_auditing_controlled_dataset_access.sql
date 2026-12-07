drop policy "Workspace members can upload dataset files" on storage.objects;
drop policy "Workspace members can download registered dataset files" on storage.objects;

revoke insert on table public.datasets from authenticated;
grant select, insert on table public.datasets to service_role;

create table public.audit_events (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid not null references auth.users (id) on delete restrict,
  workspace_id uuid not null references public.workspaces (id) on delete restrict,
  action text not null check (action in ('dataset.generate', 'dataset.download')),
  resource_type text not null check (resource_type in ('schema_version', 'dataset')),
  resource_id uuid not null,
  resource_version integer,
  created_at timestamptz not null default now(),
  check (
    (action = 'dataset.generate'
      and resource_type = 'schema_version'
      and resource_version is not null
      and resource_version > 0)
    or
    (action = 'dataset.download'
      and resource_type = 'dataset'
      and resource_version is null)
  )
);

create index audit_events_workspace_created_at_idx
  on public.audit_events (workspace_id, created_at desc, id desc);

create or replace function private.reject_audit_event_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Audit events are append-only'
    using errcode = '55000';
end;
$$;

create trigger audit_events_append_only
before update or delete on public.audit_events
for each row
execute function private.reject_audit_event_mutation();

alter table public.audit_events enable row level security;

revoke all on table public.audit_events
  from public, anon, authenticated, service_role;

revoke all on function private.reject_audit_event_mutation()
  from public, anon, authenticated, service_role;

create or replace function public.authorize_and_audit_dataset_request(
  p_actor_id uuid,
  p_workspace_id uuid,
  p_action text,
  p_resource_id uuid,
  p_resource_version integer default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_resource_type text;
  v_event_id uuid;
begin
  if p_actor_id is null
     or not exists (
       select 1
       from public.workspace_members as wm
       where wm.workspace_id = p_workspace_id
         and wm.user_id = p_actor_id
     )
  then
    raise exception 'Workspace membership is required'
      using errcode = '42501';
  end if;

  if p_action = 'dataset.generate' then
    if p_resource_version is null
       or not exists (
         select 1
         from public.schema_versions as sv
         where sv.workspace_id = p_workspace_id
           and sv.schema_id = p_resource_id
           and sv.version = p_resource_version
       )
    then
      raise exception 'Schema version was not found'
        using errcode = 'P0002';
    end if;
    v_resource_type := 'schema_version';
  elsif p_action = 'dataset.download' then
    if p_resource_version is not null
       or not exists (
         select 1
         from public.datasets as d
         where d.workspace_id = p_workspace_id
           and d.id = p_resource_id
       )
    then
      raise exception 'Dataset was not found'
        using errcode = 'P0002';
    end if;
    v_resource_type := 'dataset';
  else
    raise exception 'Unsupported dataset audit action'
      using errcode = '22023';
  end if;

  insert into public.audit_events (
    actor_id,
    workspace_id,
    action,
    resource_type,
    resource_id,
    resource_version
  )
  values (
    p_actor_id,
    p_workspace_id,
    p_action,
    v_resource_type,
    p_resource_id,
    p_resource_version
  )
  returning id into v_event_id;

  return v_event_id;
end;
$$;

revoke all on function public.authorize_and_audit_dataset_request(
  uuid, uuid, text, uuid, integer
) from public, anon, authenticated, service_role;
grant execute on function public.authorize_and_audit_dataset_request(
  uuid, uuid, text, uuid, integer
) to service_role;
