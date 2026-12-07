# TestDataHub

TestDataHub is being built as a TypeScript application using Supabase for its
managed backend.

## Requirements

- Node.js 22.18 or later
- Docker Desktop
- npm

## Local development

1. Install dependencies with `npm ci`.
2. Start the local Supabase stack with `npm run supabase:start`.
3. Copy `.env.example` to `.env.local` and fill in the local URL and anon key
   printed by `npm run supabase:status`.
4. Apply new migrations with `npm run db:migrate` and regenerate database
   types with `npm run db:types`.
5. Run the TypeScript checks with `npm run check` and the database policy tests
   with `npm run test:db`.

The local Supabase dashboard is available at `http://127.0.0.1:54323`.

## Database migrations and generated types

Create migrations with `npx supabase migration new <migration-name>`. Keep
database changes in `supabase/migrations`; do not edit the generated database
types by hand. After applying migrations locally, run `npm run db:types` and
commit the resulting `src/types/database.types.ts`.

## Users, workspaces, and access

Supabase Auth owns user accounts; workspace memberships reference
`auth.users.id`. Create a workspace through the `create_workspace` RPC so its
creator is atomically added as the first admin. Workspace members can read
their workspace and its membership list. Only admins can update workspace
details or manage members. RLS denies access outside a user's workspaces.

Every future workspace-owned table must include a `workspace_id`, enable RLS,
and scope its policies with `is_workspace_member(workspace_id)` (or the admin
check for administrative writes). Do not use a service-role key from client
code because it bypasses RLS.

## Versioned schemas

Workspace members create schema definitions through `create_schema` and append
versions through `create_schema_version`. Definitions and their generation
settings are validated in Postgres and saved together; versions cannot be
updated or deleted. See [Schema Format v1](docs/schema-format.md) for the
accepted JSON structure and reproducibility settings.

## Datasets and MVP deployment

Authenticated clients can generate and download datasets through the audited
Edge Function and list them with workspace-scoped RLS. See the
[MVP API and deployment runbook](docs/mvp-runbook.md) for TypeScript examples,
local function testing, release steps, and the current Supabase quota review.

## Supabase environments and secrets

Use separate Supabase projects for staging and production. Keep project
references and credentials in your local secret manager or GitHub Actions
environment configuration, never in source control. Local Supabase credentials
are printed by `npm run supabase:status`.

Set `SUPABASE_PROJECT_REF_STAGING` and `SUPABASE_PROJECT_REF_PRODUCTION` in
your local environment or GitHub Actions environments. For remote operations,
pass the intended project reference explicitly to the Supabase CLI and review
the target before applying migrations. Store `SUPABASE_ACCESS_TOKEN` in your
local secret manager or GitHub Actions secrets. Set Edge Function secrets using
`supabase secrets set` for the selected project; never put service-role keys or
other private credentials in client-side environment variables.
