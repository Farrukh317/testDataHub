create schema if not exists private;
revoke all on schema private from public, anon, authenticated, service_role;
grant usage on schema private to authenticated, service_role;

create or replace function private.is_valid_schema_definition(p_definition jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_entity jsonb;
  v_field jsonb;
  v_option jsonb;
  v_entity_name text;
  v_field_name text;
  v_field_type text;
  v_option_text text;
  v_entity_names text[] := array[]::text[];
  v_field_names text[];
  v_option_values text[];
  v_number numeric;
  v_min numeric;
  v_max numeric;
  v_has_min boolean;
  v_has_max boolean;
begin
  if p_definition is null
     or jsonb_typeof(p_definition) is distinct from 'object'
     or octet_length(p_definition::text) > 1048576
  then
    return false;
  end if;

  if not (p_definition ?& array['format_version', 'entities'])
     or p_definition - array['format_version', 'entities'] <> '{}'::jsonb
     or p_definition->'format_version' <> '1'::jsonb
  then
    return false;
  end if;

  if jsonb_typeof(p_definition->'entities') is distinct from 'array' then
    return false;
  end if;
  if jsonb_array_length(p_definition->'entities') not between 1 and 50 then
    return false;
  end if;

  for v_entity in
    select value from jsonb_array_elements(p_definition->'entities')
  loop
    if jsonb_typeof(v_entity) is distinct from 'object'
       or not (v_entity ?& array['name', 'count', 'fields'])
       or v_entity - array['name', 'count', 'fields'] <> '{}'::jsonb
       or jsonb_typeof(v_entity->'name') is distinct from 'string'
       or jsonb_typeof(v_entity->'count') is distinct from 'number'
    then
      return false;
    end if;

    if jsonb_typeof(v_entity->'fields') is distinct from 'array' then
      return false;
    end if;
    if jsonb_array_length(v_entity->'fields') not between 1 and 100 then
      return false;
    end if;

    v_entity_name := v_entity->>'name';
    v_number := (v_entity->>'count')::numeric;
    if v_entity_name !~ '^[A-Za-z][A-Za-z0-9_]{0,62}$'
       or lower(v_entity_name) = any(v_entity_names)
       or v_number <> trunc(v_number)
       or v_number not between 1 and 100000
    then
      return false;
    end if;
    v_entity_names := array_append(v_entity_names, lower(v_entity_name));
    v_field_names := array[]::text[];

    for v_field in
      select value from jsonb_array_elements(v_entity->'fields')
    loop
      if jsonb_typeof(v_field) is distinct from 'object'
         or not (v_field ?& array['name', 'type'])
         or jsonb_typeof(v_field->'name') is distinct from 'string'
         or jsonb_typeof(v_field->'type') is distinct from 'string'
      then
        return false;
      end if;

      v_field_name := v_field->>'name';
      v_field_type := v_field->>'type';
      if v_field_name !~ '^[A-Za-z][A-Za-z0-9_]{0,62}$'
         or lower(v_field_name) = any(v_field_names)
      then
        return false;
      end if;
      v_field_names := array_append(v_field_names, lower(v_field_name));

      if v_field_type in ('integer', 'number') then
        if v_field - array['name', 'type', 'min', 'max'] <> '{}'::jsonb then
          return false;
        end if;

        v_has_min := v_field ? 'min';
        v_has_max := v_field ? 'max';
        v_min := null;
        v_max := null;

        if v_has_min then
          if jsonb_typeof(v_field->'min') is distinct from 'number' then
            return false;
          end if;
          v_min := (v_field->>'min')::numeric;
          if v_field_type = 'integer' and v_min <> trunc(v_min) then
            return false;
          end if;
        end if;

        if v_has_max then
          if jsonb_typeof(v_field->'max') is distinct from 'number' then
            return false;
          end if;
          v_max := (v_field->>'max')::numeric;
          if v_field_type = 'integer' and v_max <> trunc(v_max) then
            return false;
          end if;
        end if;

        if v_has_min and v_has_max and v_min > v_max then
          return false;
        end if;
      elsif v_field_type = 'string' then
        if v_field - array['name', 'type', 'min_length', 'max_length'] <> '{}'::jsonb then
          return false;
        end if;

        v_has_min := v_field ? 'min_length';
        v_has_max := v_field ? 'max_length';
        v_min := null;
        v_max := null;

        if v_has_min then
          if jsonb_typeof(v_field->'min_length') is distinct from 'number' then
            return false;
          end if;
          v_min := (v_field->>'min_length')::numeric;
          if v_min <> trunc(v_min) or v_min not between 0 and 10000 then
            return false;
          end if;
        end if;

        if v_has_max then
          if jsonb_typeof(v_field->'max_length') is distinct from 'number' then
            return false;
          end if;
          v_max := (v_field->>'max_length')::numeric;
          if v_max <> trunc(v_max) or v_max not between 0 and 10000 then
            return false;
          end if;
        end if;

        if v_has_min and v_has_max and v_min > v_max then
          return false;
        end if;
      elsif v_field_type = 'enum' then
        if v_field - array['name', 'type', 'values'] <> '{}'::jsonb
        then
          return false;
        end if;

        if jsonb_typeof(v_field->'values') is distinct from 'array' then
          return false;
        end if;
        if jsonb_array_length(v_field->'values') not between 1 and 100 then
          return false;
        end if;

        v_option_values := array[]::text[];
        for v_option in
          select value from jsonb_array_elements(v_field->'values')
        loop
          if jsonb_typeof(v_option) is distinct from 'string' then
            return false;
          end if;
          v_option_text := v_option #>> '{}';
          if char_length(v_option_text) = 0
             or v_option_text = any(v_option_values)
          then
            return false;
          end if;
          v_option_values := array_append(v_option_values, v_option_text);
        end loop;
      elsif v_field_type in ('string', 'boolean', 'uuid', 'email', 'date') then
        if v_field - array['name', 'type'] <> '{}'::jsonb then
          return false;
        end if;
      else
        return false;
      end if;
    end loop;
  end loop;

  return true;
end;
$$;

create or replace function private.is_valid_generation_settings(p_settings jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_seed numeric;
  v_locale text;
  v_time_zone text;
  v_generator_version text;
begin
  if p_settings is null
     or jsonb_typeof(p_settings) is distinct from 'object'
     or octet_length(p_settings::text) > 4096
     or not (p_settings ?& array[
       'settings_version',
       'seed',
       'generator_version',
       'locale',
       'time_zone'
     ])
     or p_settings - array[
       'settings_version',
       'seed',
       'generator_version',
       'locale',
       'time_zone'
     ] <> '{}'::jsonb
     or p_settings->'settings_version' <> '1'::jsonb
     or jsonb_typeof(p_settings->'seed') is distinct from 'number'
     or jsonb_typeof(p_settings->'generator_version') is distinct from 'string'
     or jsonb_typeof(p_settings->'locale') is distinct from 'string'
     or jsonb_typeof(p_settings->'time_zone') is distinct from 'string'
  then
    return false;
  end if;

  v_seed := (p_settings->>'seed')::numeric;
  v_generator_version := p_settings->>'generator_version';
  v_locale := p_settings->>'locale';
  v_time_zone := p_settings->>'time_zone';

  return v_seed = trunc(v_seed)
    and v_seed between -2147483648 and 2147483647
    and v_generator_version ~ '^[0-9]+\.[0-9]+\.[0-9]+$'
    and v_locale ~ '^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$'
    and v_time_zone ~ '^(UTC|[A-Za-z_]+(/[A-Za-z0-9_+.-]+)+)$';
end;
$$;

create table public.schemas (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id),
  name text not null check (char_length(btrim(name)) between 1 and 100),
  created_at timestamptz not null default now(),
  unique (workspace_id, id)
);

create unique index schemas_workspace_name_idx
  on public.schemas (workspace_id, lower(name));

create table public.schema_versions (
  workspace_id uuid not null,
  schema_id uuid not null,
  version integer not null check (version > 0),
  schema_definition jsonb not null
    check (private.is_valid_schema_definition(schema_definition)),
  generation_settings jsonb not null
    check (private.is_valid_generation_settings(generation_settings)),
  created_by uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (schema_id, version),
  foreign key (workspace_id, schema_id)
    references public.schemas (workspace_id, id)
);

create index schema_versions_workspace_id_idx
  on public.schema_versions (workspace_id);

create or replace function private.reject_schema_version_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Schema versions are immutable'
    using errcode = '55000';
end;
$$;

revoke all on function private.is_valid_schema_definition(jsonb) from public, anon;
revoke all on function private.is_valid_generation_settings(jsonb) from public, anon;
revoke all on function private.reject_schema_version_mutation() from public, anon, authenticated, service_role;

create trigger schema_versions_immutable
before update or delete on public.schema_versions
for each row
execute function private.reject_schema_version_mutation();

alter table public.schemas enable row level security;
alter table public.schema_versions enable row level security;

create policy "Workspace members can view schemas"
on public.schemas
for select
to authenticated
using (public.is_workspace_member(workspace_id));

create policy "Workspace admins can rename schemas"
on public.schemas
for update
to authenticated
using (public.is_workspace_admin(workspace_id))
with check (public.is_workspace_admin(workspace_id));

create policy "Workspace members can view schema versions"
on public.schema_versions
for select
to authenticated
using (public.is_workspace_member(workspace_id));

revoke all on table public.schemas from public, anon, authenticated, service_role;
revoke all on table public.schema_versions from public, anon, authenticated, service_role;
grant select on table public.schemas to authenticated, service_role;
grant update (name) on table public.schemas to authenticated;
grant select on table public.schema_versions to authenticated, service_role;

grant execute on function private.is_valid_schema_definition(jsonb) to authenticated, service_role;
grant execute on function private.is_valid_generation_settings(jsonb) to authenticated, service_role;

create or replace function public.create_schema(
  p_workspace_id uuid,
  p_name text,
  p_schema_definition jsonb,
  p_generation_settings jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_schema_id uuid;
begin
  if v_user_id is null or not public.is_workspace_member(p_workspace_id) then
    raise exception 'Workspace membership is required to create a schema'
      using errcode = '42501';
  end if;

  insert into public.schemas (workspace_id, name)
  values (p_workspace_id, p_name)
  returning id into v_schema_id;

  insert into public.schema_versions (
    workspace_id,
    schema_id,
    version,
    schema_definition,
    generation_settings,
    created_by
  )
  values (
    p_workspace_id,
    v_schema_id,
    1,
    p_schema_definition,
    p_generation_settings,
    v_user_id
  );

  return v_schema_id;
end;
$$;

create or replace function public.create_schema_version(
  p_schema_id uuid,
  p_schema_definition jsonb,
  p_generation_settings jsonb
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_workspace_id uuid;
  v_next_version integer;
begin
  if v_user_id is null then
    raise exception 'Authentication is required to create a schema version'
      using errcode = '42501';
  end if;

  select s.workspace_id
  into v_workspace_id
  from public.schemas as s
  where s.id = p_schema_id
  for update;

  if not found or not public.is_workspace_member(v_workspace_id) then
    raise exception 'Workspace membership is required to create a schema version'
      using errcode = '42501';
  end if;

  select coalesce(max(sv.version), 0) + 1
  into v_next_version
  from public.schema_versions as sv
  where sv.schema_id = p_schema_id;

  insert into public.schema_versions (
    workspace_id,
    schema_id,
    version,
    schema_definition,
    generation_settings,
    created_by
  )
  values (
    v_workspace_id,
    p_schema_id,
    v_next_version,
    p_schema_definition,
    p_generation_settings,
    v_user_id
  );

  return v_next_version;
end;
$$;

revoke all on function public.create_schema(uuid, text, jsonb, jsonb) from public, anon;
revoke all on function public.create_schema_version(uuid, jsonb, jsonb) from public, anon;
grant execute on function public.create_schema(uuid, text, jsonb, jsonb) to authenticated;
grant execute on function public.create_schema_version(uuid, jsonb, jsonb) to authenticated;