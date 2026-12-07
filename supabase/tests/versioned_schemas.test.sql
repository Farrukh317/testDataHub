begin;

select extensions.plan(21);

insert into auth.users (id, aud, role, email)
values
  ('00000000-0000-0000-0000-000000000011', 'authenticated', 'authenticated', 'schema-admin@testdatahub.local'),
  ('00000000-0000-0000-0000-000000000012', 'authenticated', 'authenticated', 'schema-member@testdatahub.local'),
  ('00000000-0000-0000-0000-000000000013', 'authenticated', 'authenticated', 'schema-outsider@testdatahub.local');

insert into public.workspaces (id, name, environment)
values
  ('20000000-0000-0000-0000-000000000001', 'Schema Workspace', 'qa'),
  ('20000000-0000-0000-0000-000000000002', 'Other Schema Workspace', 'staging');

insert into public.workspace_members (workspace_id, user_id, role)
values
  ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000011', 'admin'),
  ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000012', 'member'),
  ('20000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000013', 'admin');

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000012', true);

select extensions.lives_ok(
  $$
    select public.create_schema(
      '20000000-0000-0000-0000-000000000001',
      'Customer Data',
      '{
        "format_version": 1,
        "entities": [{
          "name": "users",
          "count": 10,
          "fields": [
            {"name": "id", "type": "uuid"},
            {"name": "email", "type": "email"},
            {"name": "age", "type": "integer", "min": 18, "max": 100},
            {"name": "status", "type": "enum", "values": ["active", "inactive"]}
          ]
        }]
      }'::jsonb,
      '{
        "settings_version": 1,
        "seed": 12345,
        "generator_version": "1.0.0",
        "locale": "en-US",
        "time_zone": "UTC"
      }'::jsonb
    )
  $$,
  'a workspace member can create a schema and its first version'
);
select extensions.is(
  (select count(*)::integer from public.schemas where workspace_id = '20000000-0000-0000-0000-000000000001' and name = 'Customer Data'),
  1,
  'the schema is visible to its workspace member'
);
select extensions.is(
  (select min(version) from public.schema_versions where schema_id = (select id from public.schemas where name = 'Customer Data')),
  1,
  'the first schema version is numbered one'
);
select extensions.is(
  (
    select generation_settings->>'seed'
    from public.schema_versions
    where schema_id = (select id from public.schemas where name = 'Customer Data')
      and version = 1
  ),
  '12345',
  'the initial version records its deterministic seed'
);

select set_config(
  'test.schema_id',
  (select id::text from public.schemas where name = 'Customer Data'),
  true
);
select extensions.is(
  public.create_schema_version(
    current_setting('test.schema_id')::uuid,
    '{
      "format_version": 1,
      "entities": [{
        "name": "users",
        "count": 20,
        "fields": [
          {"name": "id", "type": "uuid"},
          {"name": "email", "type": "email"},
          {"name": "age", "type": "integer", "min": 18, "max": 100},
          {"name": "status", "type": "enum", "values": ["active", "inactive"]}
        ]
      }]
    }'::jsonb,
    '{
      "settings_version": 1,
      "seed": 67890,
      "generator_version": "1.0.0",
      "locale": "en-US",
      "time_zone": "UTC"
    }'::jsonb
  ),
  2,
  'a workspace member can append the next schema version'
);
select extensions.is(
  (select count(*)::integer from public.schema_versions where schema_id = current_setting('test.schema_id')::uuid),
  2,
  'both immutable versions are retained'
);
select extensions.is(
  (
    select schema_definition #>> '{entities,0,count}'
    from public.schema_versions
    where schema_id = current_setting('test.schema_id')::uuid
      and version = 1
  ),
  '10',
  'adding a version does not change the prior definition'
);
select extensions.is(
  (
    select generation_settings->>'seed'
    from public.schema_versions
    where schema_id = current_setting('test.schema_id')::uuid
      and version = 1
  ),
  '12345',
  'the prior version retains its original generation settings'
);
select extensions.is(
  (
    select generation_settings->>'seed'
    from public.schema_versions
    where schema_id = current_setting('test.schema_id')::uuid
      and version = 2
  ),
  '67890',
  'the new version stores its own generation settings'
);

select extensions.throws_ok(
  $$
    select public.create_schema(
      '20000000-0000-0000-0000-000000000001',
      'Invalid Format Version',
      '{"format_version": 2, "entities": []}'::jsonb,
      '{"settings_version": 1, "seed": 1, "generator_version": "1.0.0", "locale": "en", "time_zone": "UTC"}'::jsonb
    )
  $$,
  '23514',
  null,
  'the database rejects an unsupported schema format version'
);
select extensions.throws_ok(
  $$
    select public.create_schema(
      '20000000-0000-0000-0000-000000000001',
      'Invalid Field Type',
      '{"format_version": 1, "entities": [{"name": "users", "count": 1, "fields": [{"name": "price", "type": "money"}]}]}'::jsonb,
      '{"settings_version": 1, "seed": 1, "generator_version": "1.0.0", "locale": "en", "time_zone": "UTC"}'::jsonb
    )
  $$,
  '23514',
  null,
  'the database rejects an unsupported field type'
);
select extensions.throws_ok(
  $$
    select public.create_schema(
      '20000000-0000-0000-0000-000000000001',
      'Invalid Generator Version',
      '{"format_version": 1, "entities": [{"name": "users", "count": 1, "fields": [{"name": "id", "type": "uuid"}]}]}'::jsonb,
      '{"settings_version": 1, "seed": 1, "generator_version": "v1", "locale": "en", "time_zone": "UTC"}'::jsonb
    )
  $$,
  '23514',
  null,
  'the database rejects invalid generator version settings'
);
select extensions.throws_ok(
  $$
    select public.create_schema(
      '20000000-0000-0000-0000-000000000001',
      'Invalid Seed',
      '{"format_version": 1, "entities": [{"name": "users", "count": 1, "fields": [{"name": "id", "type": "uuid"}]}]}'::jsonb,
      '{"settings_version": 1, "seed": 1.5, "generator_version": "1.0.0", "locale": "en", "time_zone": "UTC"}'::jsonb
    )
  $$,
  '23514',
  null,
  'the database rejects non-integer seeds'
);
select extensions.throws_ok(
  $$
    select public.create_schema(
      '20000000-0000-0000-0000-000000000001',
      'Duplicate Fields',
      '{"format_version": 1, "entities": [{"name": "users", "count": 1, "fields": [{"name": "id", "type": "uuid"}, {"name": "ID", "type": "uuid"}]}]}'::jsonb,
      '{"settings_version": 1, "seed": 1, "generator_version": "1.0.0", "locale": "en", "time_zone": "UTC"}'::jsonb
    )
  $$,
  '23514',
  null,
  'the database rejects case-insensitive duplicate field names'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000013', true);
select extensions.is(
  (select count(*)::integer from public.schemas where id = current_setting('test.schema_id')::uuid),
  0,
  'a user from another workspace cannot read the schema'
);
select extensions.is(
  (select count(*)::integer from public.schema_versions where schema_id = current_setting('test.schema_id')::uuid),
  0,
  'a user from another workspace cannot read its versions'
);
select extensions.throws_ok(
  $$
    select public.create_schema(
      '20000000-0000-0000-0000-000000000001',
      'Unauthorized Schema',
      '{"format_version": 1, "entities": [{"name": "users", "count": 1, "fields": [{"name": "id", "type": "uuid"}]}]}'::jsonb,
      '{"settings_version": 1, "seed": 1, "generator_version": "1.0.0", "locale": "en", "time_zone": "UTC"}'::jsonb
    )
  $$,
  '42501',
  null,
  'a user from another workspace cannot create a schema there'
);
select extensions.throws_ok(
  $$
    select public.create_schema_version(
      current_setting('test.schema_id')::uuid,
      '{"format_version": 1, "entities": [{"name": "users", "count": 1, "fields": [{"name": "id", "type": "uuid"}]}]}'::jsonb,
      '{"settings_version": 1, "seed": 1, "generator_version": "1.0.0", "locale": "en", "time_zone": "UTC"}'::jsonb
    )
  $$,
  '42501',
  null,
  'a user from another workspace cannot create a schema version'
);
select extensions.throws_ok(
  $$
    insert into public.schema_versions (
      workspace_id, schema_id, version, schema_definition, generation_settings, created_by
    )
    values (
      '20000000-0000-0000-0000-000000000001',
      current_setting('test.schema_id')::uuid,
      3,
      '{"format_version": 1, "entities": [{"name": "users", "count": 1, "fields": [{"name": "id", "type": "uuid"}]}]}'::jsonb,
      '{"settings_version": 1, "seed": 1, "generator_version": "1.0.0", "locale": "en", "time_zone": "UTC"}'::jsonb,
      auth.uid()
    )
  $$,
  '42501',
  null,
  'members must use the version creation function instead of inserting versions directly'
);

reset role;
select extensions.throws_ok(
  $$
    update public.schema_versions
    set schema_definition = '{}'::jsonb
    where schema_id = current_setting('test.schema_id')::uuid and version = 1
  $$,
  '55000',
  null,
  'a schema version cannot be updated'
);
select extensions.throws_ok(
  $$
    delete from public.schema_versions
    where schema_id = current_setting('test.schema_id')::uuid and version = 1
  $$,
  '55000',
  null,
  'a schema version cannot be deleted'
);

select * from extensions.finish();
rollback;
