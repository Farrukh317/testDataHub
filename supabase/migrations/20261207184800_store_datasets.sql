alter table public.schema_versions
  add constraint schema_versions_workspace_schema_version_key
  unique (workspace_id, schema_id, version);

insert into storage.buckets (
  id,
  name,
  public,
  file_size_limit,
  allowed_mime_types
)
values (
  'generated-datasets',
  'generated-datasets',
  false,
  5242880,
  array['application/json']
);

create table public.datasets (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id),
  schema_id uuid not null,
  schema_version integer not null,
  seed integer not null,
  format text not null check (format = 'json'),
  record_count bigint not null check (record_count > 0),
  checksum_sha256 text not null
    check (checksum_sha256 ~ '^[0-9a-f]{64}$'),
  generator_version text not null
    check (generator_version ~ '^[0-9]+\.[0-9]+\.[0-9]+$'),
  storage_path text not null unique,
  created_by uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  foreign key (workspace_id, schema_id, schema_version)
    references public.schema_versions (workspace_id, schema_id, version),
  check (
    storage_path = workspace_id::text || '/' || id::text || '.json'
  )
);

create index datasets_workspace_created_at_idx
  on public.datasets (workspace_id, created_at desc, id desc);

create or replace function private.dataset_storage_object_exists(
  p_bucket_id text,
  p_storage_path text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from storage.objects as o
    where o.bucket_id = p_bucket_id
      and o.name = p_storage_path
  );
$$;

create or replace function private.reject_dataset_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Datasets are immutable'
    using errcode = '55000';
end;
$$;

create trigger datasets_immutable
before update or delete on public.datasets
for each row
execute function private.reject_dataset_mutation();

alter table public.datasets enable row level security;

create policy "Workspace members can view datasets"
on public.datasets
for select
to authenticated
using (public.is_workspace_member(workspace_id));

create policy "Workspace members can register datasets"
on public.datasets
for insert
to authenticated
with check (
  public.is_workspace_member(workspace_id)
  and created_by = (select auth.uid())
  and private.dataset_storage_object_exists(
    'generated-datasets',
    storage_path
  )
);

create policy "Workspace members can upload dataset files"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'generated-datasets'
  and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.json$'
  and exists (
    select 1
    from public.workspaces as w
    where w.id::text = lower(split_part(storage.objects.name, '/', 1))
      and public.is_workspace_member(w.id)
  )
);

create policy "Workspace members can download registered dataset files"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'generated-datasets'
  and exists (
    select 1
    from public.datasets as d
    where d.storage_path = name
      and d.workspace_id::text = split_part(name, '/', 1)
      and public.is_workspace_member(d.workspace_id)
  )
);

revoke all on table public.datasets from public, anon, authenticated, service_role;
grant select, insert on table public.datasets to authenticated;

revoke all on function private.dataset_storage_object_exists(text, text)
  from public, anon, authenticated, service_role;
revoke all on function private.reject_dataset_mutation()
  from public, anon, authenticated, service_role;
grant execute on function private.dataset_storage_object_exists(text, text)
  to authenticated;
