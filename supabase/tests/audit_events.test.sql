begin;

select extensions.plan(14);

insert into auth.users (id, aud, role, email)
values
  ('00000000-0000-0000-0000-000000000041', 'authenticated', 'authenticated', 'audit-actor@testdatahub.local'),
  ('00000000-0000-0000-0000-000000000042', 'authenticated', 'authenticated', 'audit-outsider@testdatahub.local');

insert into public.workspaces (id, name, environment)
values ('50000000-0000-0000-0000-000000000001', 'Audit Workspace', 'qa');

insert into public.workspace_members (workspace_id, user_id, role)
values (
  '50000000-0000-0000-0000-000000000001',
  '00000000-0000-0000-0000-000000000041',
  'admin'
);

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000041', true);
select set_config(
  'test.audit_schema_id',
  public.create_schema(
    '50000000-0000-0000-0000-000000000001',
    'Audit Schema',
    '{"format_version": 1, "entities": [{"name": "users", "count": 1, "fields": [{"name": "id", "type": "uuid"}]}]}'::jsonb,
    '{"settings_version": 1, "seed": 1, "generator_version": "1.0.0", "locale": "en-US", "time_zone": "UTC"}'::jsonb
  )::text,
  true
);

reset role;

insert into public.datasets (
  id, workspace_id, schema_id, schema_version, seed, format, record_count,
  checksum_sha256, generator_version, storage_path, created_by
)
values (
  '60000000-0000-0000-0000-000000000002',
  '50000000-0000-0000-0000-000000000001',
  current_setting('test.audit_schema_id')::uuid,
  1, 1, 'json', 1, repeat('a', 64), '1.0.0',
  '50000000-0000-0000-0000-000000000001/60000000-0000-0000-0000-000000000002.json',
  '00000000-0000-0000-0000-000000000041'
);

set local role service_role;

select extensions.lives_ok(
  $$
    select public.authorize_and_audit_dataset_request(
      '00000000-0000-0000-0000-000000000041',
      '50000000-0000-0000-0000-000000000001',
      'dataset.generate',
      current_setting('test.audit_schema_id')::uuid,
      1
    )
  $$,
  'the controlled backend can authorize and audit generation atomically'
);

reset role;

select extensions.throws_ok(
  $$
    insert into public.audit_events (
      actor_id, workspace_id, action, resource_type, resource_id, resource_version
    )
    values (
      '00000000-0000-0000-0000-000000000041',
      '50000000-0000-0000-0000-000000000001',
      'dataset.generate',
      'schema_version',
      current_setting('test.audit_schema_id')::uuid,
      null
    )
  $$,
  '23514',
  null,
  'generation audit rows require a positive schema version'
);

select extensions.is(
  (
    select actor_id::text || ':' || workspace_id::text || ':' || action || ':' ||
      resource_type || ':' || resource_id::text || ':' || resource_version::text ||
      ':' || (created_at is not null)::text
    from public.audit_events
    where action = 'dataset.generate'
  ),
  '00000000-0000-0000-0000-000000000041:50000000-0000-0000-0000-000000000001:dataset.generate:schema_version:' ||
    current_setting('test.audit_schema_id') || ':1:true',
  'generation audit rows record actor, workspace, action, resource, version, and timestamp'
);

set local role service_role;

select extensions.lives_ok(
  $$
    select public.authorize_and_audit_dataset_request(
      '00000000-0000-0000-0000-000000000041',
      '50000000-0000-0000-0000-000000000001',
      'dataset.download',
      '60000000-0000-0000-0000-000000000002',
      null
    )
  $$,
  'the controlled backend can authorize and audit downloads atomically'
);

select extensions.throws_ok(
  $$
    insert into public.audit_events (
      actor_id, workspace_id, action, resource_type, resource_id, resource_version
    )
    values (
      '00000000-0000-0000-0000-000000000041',
      '50000000-0000-0000-0000-000000000001',
      'dataset.generate',
      'schema_version',
      current_setting('test.audit_schema_id')::uuid,
      1
    )
  $$,
  '42501',
  null,
  'the backend cannot bypass the atomic authorization-and-audit function'
);

select extensions.throws_ok(
  $$
    select public.authorize_and_audit_dataset_request(
      '00000000-0000-0000-0000-000000000042',
      '50000000-0000-0000-0000-000000000001',
      'dataset.download',
      '60000000-0000-0000-0000-000000000002',
      null
    )
  $$,
  '42501',
  null,
  'the controlled backend refuses to audit a non-member download'
);

reset role;

select extensions.is(
  (select count(*)::integer from public.audit_events),
  2,
  'unauthorized requests do not create authorized-action audit events'
);

select extensions.is(
  (
    select actor_id::text || ':' || workspace_id::text || ':' || action || ':' ||
      resource_type || ':' || resource_id::text || ':' ||
      (resource_version is null)::text || ':' || (created_at is not null)::text
    from public.audit_events
    where action = 'dataset.download'
  ),
  '00000000-0000-0000-0000-000000000041:50000000-0000-0000-0000-000000000001:dataset.download:dataset:60000000-0000-0000-0000-000000000002:true:true',
  'download audit rows record actor, workspace, action, resource, and timestamp'
);

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000041', true);

select extensions.throws_ok(
  $$
    insert into public.audit_events (
      actor_id, workspace_id, action, resource_type, resource_id, resource_version
    )
    values (
      auth.uid(),
      '50000000-0000-0000-0000-000000000001',
      'dataset.generate',
      'schema_version',
      current_setting('test.audit_schema_id')::uuid,
      1
    )
  $$,
  '42501',
  null,
  'authenticated users cannot write audit events directly'
);

select extensions.throws_ok(
  $$ update public.audit_events set action = 'dataset.download' where action = 'dataset.generate' $$,
  '42501',
  null,
  'authenticated users cannot update audit events'
);

select extensions.throws_ok(
  $$ delete from public.audit_events where action = 'dataset.generate' $$,
  '42501',
  null,
  'authenticated users cannot delete audit events'
);

select extensions.throws_ok(
  $$
    select public.authorize_and_audit_dataset_request(
      auth.uid(),
      '50000000-0000-0000-0000-000000000001',
      'dataset.generate',
      current_setting('test.audit_schema_id')::uuid,
      1
    )
  $$,
  '42501',
  null,
  'only the service backend can invoke the audit authorization function'
);

reset role;

select extensions.throws_ok(
  $$ update public.audit_events set action = 'dataset.download' where action = 'dataset.generate' $$,
  '55000',
  null,
  'audit events remain append-only even for database owners'
);

select extensions.throws_ok(
  $$ delete from public.audit_events where action = 'dataset.generate' $$,
  '55000',
  null,
  'audit events cannot be deleted'
);

select * from extensions.finish();
rollback;
