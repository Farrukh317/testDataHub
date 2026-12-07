begin;

select extensions.plan(12);

insert into auth.users (id, aud, role, email)
values
  ('00000000-0000-0000-0000-000000000031', 'authenticated', 'authenticated', 'dataset-member@testdatahub.local'),
  ('00000000-0000-0000-0000-000000000032', 'authenticated', 'authenticated', 'dataset-outsider@testdatahub.local');

insert into public.workspaces (id, name, environment)
values
  ('30000000-0000-0000-0000-000000000001', 'Dataset Workspace', 'qa'),
  ('30000000-0000-0000-0000-000000000002', 'Other Dataset Workspace', 'staging');

insert into public.workspace_members (workspace_id, user_id, role)
values
  ('30000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000031', 'admin'),
  ('30000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000032', 'admin');

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000031', true);

select set_config(
  'test.dataset_schema_id',
  public.create_schema(
    '30000000-0000-0000-0000-000000000001',
    'Dataset Schema',
    '{"format_version": 1, "entities": [{"name": "users", "count": 2, "fields": [{"name": "id", "type": "uuid"}]}]}'::jsonb,
    '{"settings_version": 1, "seed": 17, "generator_version": "1.0.0", "locale": "en-US", "time_zone": "UTC"}'::jsonb
  )::text,
  true
);

reset role;

insert into storage.objects (bucket_id, name, owner_id, metadata)
values (
  'generated-datasets',
  '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001.json',
  '00000000-0000-0000-0000-000000000031',
  '{"mimetype": "application/json"}'::jsonb
);

insert into public.datasets (
  id, workspace_id, schema_id, schema_version, seed, format, record_count,
  checksum_sha256, generator_version, storage_path, created_by
)
values (
  '40000000-0000-0000-0000-000000000001',
  '30000000-0000-0000-0000-000000000001',
  current_setting('test.dataset_schema_id')::uuid,
  1, 17, 'json', 2, repeat('a', 64), '1.0.0',
  '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001.json',
  '00000000-0000-0000-0000-000000000031'
);

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000031', true);

select extensions.is(
  (
    select format || ':' || seed::text || ':' || record_count::text || ':' || checksum_sha256
    from public.datasets
    where id = '40000000-0000-0000-0000-000000000001'
  ),
  'json:17:2:' || repeat('a', 64),
  'dataset metadata stores its format, seed, count, and checksum'
);

select extensions.is(
  (select count(*)::integer from public.datasets where workspace_id = '30000000-0000-0000-0000-000000000001'),
  1,
  'workspace members can list their datasets'
);

select extensions.is(
  (select count(*)::integer from storage.objects where bucket_id = 'generated-datasets'),
  0,
  'workspace members cannot bypass the audited download backend'
);

select extensions.throws_ok(
  $$
    insert into storage.objects (bucket_id, name, owner_id, metadata)
    values (
      'generated-datasets',
      '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000002.json',
      auth.uid()::text,
      '{"mimetype": "application/json"}'::jsonb
    )
  $$,
  '42501',
  null,
  'workspace members cannot upload outside the audited generation backend'
);

select extensions.throws_ok(
  $$
    insert into public.datasets (
      id, workspace_id, schema_id, schema_version, seed, format, record_count,
      checksum_sha256, generator_version, storage_path, created_by
    )
    values (
      '40000000-0000-0000-0000-000000000002',
      '30000000-0000-0000-0000-000000000001',
      current_setting('test.dataset_schema_id')::uuid,
      1, 18, 'json', 2, repeat('b', 64), '1.0.0',
      '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000002.json',
      auth.uid()
    )
  $$,
  '42501',
  null,
  'workspace members cannot register datasets outside the audited backend'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000032', true);

select extensions.is(
  (select count(*)::integer from public.datasets),
  0,
  'a non-member cannot list another workspace datasets'
);

select extensions.is(
  (select count(*)::integer from storage.objects where bucket_id = 'generated-datasets'),
  0,
  'a non-member cannot access another workspace dataset files'
);

select extensions.throws_ok(
  $$
    insert into storage.objects (bucket_id, name, owner_id, metadata)
    values (
      'generated-datasets',
      '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000002.json',
      auth.uid()::text,
      '{"mimetype": "application/json"}'::jsonb
    )
  $$,
  '42501',
  null,
  'a non-member cannot upload into another workspace'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000031', true);

select extensions.throws_ok(
  $$
    insert into public.datasets (
      id, workspace_id, schema_id, schema_version, seed, format, record_count,
      checksum_sha256, generator_version, storage_path, created_by
    )
    values (
      '40000000-0000-0000-0000-000000000002',
      '30000000-0000-0000-0000-000000000001',
      current_setting('test.dataset_schema_id')::uuid,
      1, 18, 'json', 2, repeat('b', 64), '1.0.0',
      '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000002.json',
      auth.uid()
    )
  $$,
  '42501',
  null,
  'metadata cannot be registered without its uploaded object'
);

select extensions.throws_ok(
  $$
    update public.datasets
    set seed = 99
    where id = '40000000-0000-0000-0000-000000000001'
  $$,
  '42501',
  null,
  'workspace members cannot update dataset metadata'
);

reset role;

select extensions.throws_ok(
  $$
    update public.datasets
    set seed = 99
    where id = '40000000-0000-0000-0000-000000000001'
  $$,
  '55000',
  null,
  'dataset metadata is immutable even for database owners'
);

select extensions.throws_ok(
  $$
    delete from public.datasets
    where id = '40000000-0000-0000-0000-000000000001'
  $$,
  '55000',
  null,
  'dataset metadata cannot be deleted'
);

select * from extensions.finish();
rollback;
