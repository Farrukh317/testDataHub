# MVP API and deployment runbook

## Requirements and local setup

Install Node.js 22.18 or later, npm, Docker, and the Supabase CLI. From the
repository root:

```sh
npm ci
npm run supabase:start
npx supabase status
npm run db:reset
```

`db:reset` resets only the local database, applies all migrations, and loads the
local seed file. Use it for local development and tests, not as a remote
deployment command. Local Studio is at `http://127.0.0.1:54323`.

Run the application checks and database policy tests:

```sh
npm run check
npm run build
npm run test:db
```

Run the Edge Function locally in a separate terminal:

```sh
npx supabase functions serve dataset-operations
```

The function is available at
`http://127.0.0.1:54321/functions/v1/dataset-operations`. Local function serving
requires Docker. The function itself validates the user's bearer token; never
disable authentication or send the service-role key from a client.

## TypeScript client example

Create a typed Supabase client in the application using the project's URL and
publishable (formerly anon) key. The key is public; do not put a service-role
key in browser or mobile configuration.

```ts
import { createClient } from '@supabase/supabase-js';
import type { Database, Json } from './types/database.types.js';
import {
  downloadDataset,
  generateAndStoreDataset,
  listDatasets,
} from './datasets/dataset-store.js';

const supabase = createClient<Database>(SUPABASE_URL, SUPABASE_ANON_KEY);

const { data: userResult, error: userError } = await supabase.auth.getUser();
if (userError || !userResult.user) {
  throw userError ?? new Error('Sign in before using a workspace.');
}

const { data: workspaceId, error: workspaceError } = await supabase.rpc(
  'create_workspace',
  { p_name: 'QA workspace', p_environment: 'qa' },
);
if (workspaceError || !workspaceId) {
  throw workspaceError ?? new Error('Workspace creation returned no ID.');
}

const schemaDefinition = {
  format_version: 1,
  entities: [
    {
      name: 'users',
      count: 100,
      fields: [
        { name: 'id', type: 'uuid' },
        { name: 'email', type: 'email' },
        { name: 'active', type: 'boolean' },
        { name: 'plan', type: 'enum', values: ['free', 'pro'] },
      ],
    },
  ],
} satisfies Json;

const generationSettings = {
  settings_version: 1,
  seed: 12345,
  generator_version: '1.0.0',
  locale: 'en-US',
  time_zone: 'UTC',
} satisfies Json;

const { data: schemaId, error: schemaError } = await supabase.rpc(
  'create_schema',
  {
    p_workspace_id: workspaceId,
    p_name: 'QA users',
    p_schema_definition: schemaDefinition,
    p_generation_settings: generationSettings,
  },
);
if (schemaError || !schemaId) {
  throw schemaError ?? new Error('Schema creation returned no ID.');
}

const dataset = await generateAndStoreDataset(supabase, {
  workspaceId,
  schemaId,
  schemaVersion: 1,
  seed: 12345,
});

const datasets = await listDatasets(supabase, workspaceId, {
  limit: 20,
  offset: 0,
});
console.log(`Found ${datasets.length} datasets.`);

const file = await downloadDataset(supabase, dataset.id);
const objectUrl = URL.createObjectURL(file);
const link = document.createElement('a');
link.href = objectUrl;
link.download = `dataset-${dataset.id}.json`;
document.body.append(link);
link.click();
link.remove();
window.setTimeout(() => URL.revokeObjectURL(objectUrl), 0);
```

In an existing application, use the signed-in user's workspace and schema IDs
instead of creating them each time. `listDatasets` is workspace-RLS-scoped;
generation and download use the controlled `dataset-operations` Edge Function,
which audits and authorizes those requests. All client helpers throw on
function, database, and pagination errors.

## Direct function request

The TypeScript client helpers call the same endpoint. For manual testing, send a
signed-in user's access token and the public project key:

```sh
curl --request POST 'https://PROJECT_REF.supabase.co/functions/v1/dataset-operations' \
  --header 'apikey: SUPABASE_ANON_KEY' \
  --header 'Authorization: Bearer USER_ACCESS_TOKEN' \
  --header 'Content-Type: application/json' \
  --data '{
    "action": "generate",
    "workspaceId": "WORKSPACE_UUID",
    "schemaId": "SCHEMA_UUID",
    "schemaVersion": 1,
    "seed": 12345
  }'
```

Generation returns dataset metadata (HTTP 201). To download, send
`{"action":"download","datasetId":"DATASET_UUID"}` with the same headers; the
response body is the verified JSON file. Invalid tokens return 401, invalid
requests return 400, and absent or unauthorized resources return 404. Do not
replay the example with real IDs or tokens in public logs or documentation.

## Staging and production deployment

Use separate Supabase projects for staging and production. Review the selected
project reference before every remote migration or function deployment.

1. Authenticate and link the intended environment:

   ```sh
   npx supabase login
   npx supabase projects list
   npx supabase link --project-ref YOUR_STAGING_PROJECT_REF
   ```

2. Deploy migrations and the Edge Function:

   ```sh
   npx supabase db push
   npx supabase functions deploy dataset-operations
   ```

3. Repeat with the production project reference only after staging checks pass.
   Verify the deployed function with a real authenticated staging account and
   confirm generation, listing, download, audit rows, and denied cross-workspace
   access before promoting.

The function needs the Supabase URL, anon/publishable key, and service-role key
in its server-side runtime environment. Supabase provides its project runtime
values to Edge Functions. Keep the service-role key exclusively on the
server-side; never add it to `.env` files consumed by a frontend or to source
control. For any additional function secrets, use the Supabase Dashboard or
`supabase secrets set` for the intended project.

With Docker available, the standard CLI deployment bundles locally and supports
the documented 20 MB function limit. If Docker is unavailable, the CLI may fall
back to server-side/API bundling, which has a 5 MB limit; keep Docker available
or verify that the generated bundle fits before using `--use-api`. This
generator imports Faker locales, so validate the actual bundle when dependencies
change.

## Quota and capacity review

The following published plan quotas are a point-in-time planning reference;
verify the [pricing page](https://supabase.com/pricing) and
[current Edge Function limits](https://supabase.com/docs/guides/functions/limits)
before launch because plans and limits can change.

| Resource                   |          Free |                                 Pro | MVP impact                                                                                         |
| -------------------------- | ------------: | ----------------------------------: | -------------------------------------------------------------------------------------------------- |
| Database                   |        500 MB |       8 GB included; then $0.125/GB | Dataset metadata and append-only audit events share this quota with all other database data.       |
| Auth monthly active users  |        50,000 | 100,000 included; then $0.00325/MAU | Account volume is unlikely to be the first MVP quota.                                              |
| Storage                    |          1 GB |    100 GB included; then $0.0213/GB | Retained datasets accumulate until deleted by an authorized retention process.                     |
| Egress                     |          5 GB |      250 GB included; then $0.09/GB | Each download returns the whole file through the Edge Function.                                    |
| Edge Function invocations  | 500,000/month |    2 million/month; then $2/million | Each generation and each download is one invocation. Listing uses the Data API, not this function. |
| Global maximum upload size |         50 MB |                        Up to 500 GB | The application's bucket is much lower: 5 MiB/object.                                              |

Free projects may also be paused after one week of inactivity; Pro projects are
not paused for inactivity.

This MVP's Edge generation uses the generator defaults of 1,000 records and
1 MiB serialized output, and the bucket caps each object at 5 MiB. At the
1 MiB ceiling, 1 GB holds roughly 950 datasets and 100 GB roughly 95,000,
before Storage overhead. Likewise, 5 GB of egress is roughly 4,700 full
1 MiB downloads; 250 GB is roughly 238,000. These are capacity illustrations,
not traffic forecasts, and real usage includes object sizes, headers, and
other project traffic. The database, Auth, and Storage are shared with the
rest of the project.

For example, 100 generations and 4,000 downloads use 4,100 of the Free plan's
500,000 monthly function invocations, but 4,000 full-size downloads approach
the 5 GB Free egress allowance. Storage retention can also reach the Free
allowance after roughly 950 maximum-size generated datasets. For an MVP,
monitor Storage and egress first, set a retention policy before accumulated
datasets approach the quota, and alert on function invocations and errors.
Do not silently delete dataset records or objects: any future retention
feature must preserve workspace authorization and audit requirements.

Hosted Edge Functions have 256 MB maximum memory, 2 seconds of CPU time,
150 seconds wall-clock on Free or 400 seconds on Pro+, and a 150-second idle
timeout. A locally fast Node benchmark does not establish hosted Edge capacity;
the CPU ceiling and output size should be rechecked under realistic hosted
schemas before raising the current 1,000-record/1-MiB Edge defaults. The
function bundle limit is 20 MB with local CLI bundling and 5 MB when bundled
server-side.

Sources:

- [Supabase pricing and included quotas](https://supabase.com/pricing)
- [Edge Functions limits](https://supabase.com/docs/guides/functions/limits)
- [Storage upload limits](https://supabase.com/docs/guides/storage/uploads/file-limits)
- [Deploy Edge Functions](https://supabase.com/docs/guides/functions/deploy)
- [Local Edge Function development](https://supabase.com/docs/guides/functions/quickstart)
