begin;

create extension if not exists pgtap with schema extensions;

select extensions.plan(19);

insert into auth.users (id, aud, role, email)
values
  ('00000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'admin@testdatahub.local'),
  ('00000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'member@testdatahub.local'),
  ('00000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'outsider@testdatahub.local'),
  ('00000000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'invitee@testdatahub.local');

insert into public.workspaces (id, name, environment)
values
  ('10000000-0000-0000-0000-000000000001', 'Workspace One', 'qa'),
  ('10000000-0000-0000-0000-000000000002', 'Workspace Two', 'staging');

insert into public.workspace_members (workspace_id, user_id, role)
values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'admin'),
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'member'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000003', 'admin');

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', true);

select extensions.lives_ok(
  $$ select public.create_workspace('RPC Workspace', 'qa') $$,
  'an authenticated user can create a workspace'
);
select extensions.is(
  (select count(*)::integer from public.workspaces where name = 'RPC Workspace'),
  1,
  'the new workspace is visible to its creator'
);
select extensions.ok(
  public.is_workspace_admin(
    (select id from public.workspaces where name = 'RPC Workspace')
  ),
  'the creator is the initial workspace admin'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);

select extensions.is(
  (select count(*)::integer from public.workspaces where id = '10000000-0000-0000-0000-000000000001'),
  1,
  'an admin can view their workspace'
);
select extensions.lives_ok(
  $$ update public.workspaces set name = 'Workspace One Updated' where id = '10000000-0000-0000-0000-000000000001' $$,
  'an admin can update their workspace'
);
select extensions.is(
  (select name from public.workspaces where id = '10000000-0000-0000-0000-000000000001'),
  'Workspace One Updated',
  'the admin workspace update is persisted'
);
select extensions.lives_ok(
  $$ insert into public.workspace_members (workspace_id, user_id, role) values ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000004', 'member') $$,
  'an admin can add a workspace member'
);
select extensions.is(
  (select count(*)::integer from public.workspace_members where workspace_id = '10000000-0000-0000-0000-000000000001' and user_id = '00000000-0000-0000-0000-000000000004'),
  1,
  'the invited member is stored in the workspace'
);
select extensions.is(
  (select count(*)::integer from public.workspace_members where workspace_id = '10000000-0000-0000-0000-000000000001'),
  3,
  'an admin can view the workspace membership list'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);

select extensions.is(
  (select count(*)::integer from public.workspaces where id = '10000000-0000-0000-0000-000000000001'),
  1,
  'a member can view their workspace'
);
select extensions.throws_ok(
  $$ insert into public.workspaces (name) values ('Unauthorized Workspace') $$,
  '42501',
  null,
  'a member cannot create a workspace without using the owner RPC'
);
select extensions.throws_ok(
  $$ insert into public.workspace_members (workspace_id, user_id, role) values ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003', 'member') $$,
  '42501',
  null,
  'a member cannot add another user to the workspace'
);
with changed as (
  update public.workspace_members
  set role = 'admin'
  where workspace_id = '10000000-0000-0000-0000-000000000001'
    and user_id = auth.uid()
  returning 1
)
select extensions.is(
  (select count(*)::integer from changed),
  0,
  'a member cannot promote themselves to admin'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);

select extensions.is(
  (select count(*)::integer from public.workspaces where id = '10000000-0000-0000-0000-000000000001'),
  0,
  'a user from another workspace cannot view this workspace'
);
select extensions.is(
  (select count(*)::integer from public.workspace_members where workspace_id = '10000000-0000-0000-0000-000000000001'),
  0,
  'a user from another workspace cannot view its membership list'
);
with changed as (
  update public.workspaces
  set name = 'Unauthorized Update'
  where id = '10000000-0000-0000-0000-000000000001'
  returning 1
)
select extensions.is(
  (select count(*)::integer from changed),
  0,
  'a user from another workspace cannot update this workspace'
);
select extensions.throws_ok(
  $$ insert into public.workspace_members (workspace_id, user_id, role) values ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003', 'member') $$,
  '42501',
  null,
  'a user from another workspace cannot add themselves as a member'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);

select extensions.throws_ok(
  $$ delete from public.workspace_members where workspace_id = '10000000-0000-0000-0000-000000000001' and user_id = auth.uid() $$,
  '23514',
  null,
  'the last workspace admin cannot remove themselves'
);
select extensions.lives_ok(
  $$ delete from public.workspace_members where workspace_id = '10000000-0000-0000-0000-000000000001' and user_id = '00000000-0000-0000-0000-000000000004' $$,
  'an admin can remove a non-admin member'
);

select * from extensions.finish();
rollback;
