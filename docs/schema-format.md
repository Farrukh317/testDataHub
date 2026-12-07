# Schema Format v1

Schema definitions are JSON objects stored in immutable schema versions. The
database validates the format on every version insert, including inserts made
through Supabase's Data API.

## Definition

```json
{
  "format_version": 1,
  "entities": [
    {
      "name": "users",
      "count": 100,
      "fields": [
        { "name": "id", "type": "uuid" },
        { "name": "email", "type": "email" },
        { "name": "age", "type": "integer", "min": 18, "max": 100 },
        { "name": "active", "type": "boolean" },
        { "name": "plan", "type": "enum", "values": ["free", "pro"] }
      ]
    }
  ]
}
```

The v1 validator accepts only the properties shown for each field type; unknown
properties are rejected so a misspelled setting cannot silently change
generation behavior.

- `format_version` must be `1`.
- There must be 1–50 entities. Names use ASCII letters, digits, or underscores,
  start with a letter, and are unique case-insensitively.
- Each entity has a `count` from 1 to 100,000 and 1–100 fields.
- Field names follow the same naming rule and are unique case-insensitively
  within an entity.
- Supported field types are `string`, `integer`, `number`, `boolean`, `uuid`,
  `email`, `date`, and `enum`.
- `string` respects its optional length bounds; `integer` and `number` respect
  their optional numeric bounds. `boolean` emits a boolean, `uuid` a canonical
  UUID, `email` a synthetic address, `date` an ISO `YYYY-MM-DD` date, and
  `enum` one of its declared values.
- `integer` and `number` may specify `min` and/or `max`; integer bounds must be
  whole numbers and the minimum cannot exceed the maximum.
- `string` may specify `min_length` and/or `max_length`, each from 0 to 10,000.
- `enum` requires 1–100 distinct, non-empty string values.
- A definition is limited to 1 MiB.

## Generation settings v1

Every schema version stores settings that influence repeatability:

```json
{
  "settings_version": 1,
  "seed": 12345,
  "generator_version": "1.0.0",
  "locale": "en-US",
  "time_zone": "UTC"
}
```

All five properties are required. The seed must be a signed 32-bit integer;
`generator_version` must use `major.minor.patch`; locale and time zone must be
non-empty supported-format strings. Future settings changes require a new
settings version. The generator must honor these stored values for a dataset
to be reproducible.

## Deterministic generation

The TypeScript generator accepts a schema version and an explicit signed
32-bit seed. The explicit seed is used instead of the version's stored seed and
is returned in the result metadata. Results include the schema ID and version,
generator version, seed, record count, effective generation settings, and
generated entities and records.

The generator is versioned as `1.0.0` and uses the exact
`@faker-js/faker@10.6.0` dependency version from `package.json`. Changes to
generation behavior or the data-library version require a deliberate generator
version change so older schema settings cannot silently use new behavior.

Synchronous generation defaults to at most 1,000 records and 1 MiB of
serialized output. Callers may set lower or higher per-call limits, up to hard
caps of 5,000 records and 5 MiB. Requests beyond either cap fail before
returning a partial dataset. Edge Function callers should set per-call limits
appropriate to their execution budget.

## Dataset storage and reuse

Generated datasets are serialized as compact JSON and stored in the private
`generated-datasets` Supabase Storage bucket. The bucket accepts JSON files up
to 5 MiB. Object paths are immutable and use
`<workspace-id>/<dataset-id>.json`; backend uploads always disable upsert, and
normal application roles have no Storage upload, update, delete, or download
policy for these files.

The `datasets` table stores workspace ID, schema ID and version, explicit seed,
format (`json`), record count, generator version, SHA-256 checksum of the exact
stored bytes, immutable object path, creator, and creation time. A dataset row
is registered by the controlled backend only after an upload. Dataset listing
uses workspace-member RLS. Generation and download go through the
`dataset-operations` Edge Function, which validates the caller, checks
workspace membership, and records the audit event before generating or serving
the file. Downloads verify the checksum before returning file bytes. Unregistered
uploaded objects remain private and are not listed or downloadable through the
app.

Use the authenticated TypeScript operations in
[`src/datasets/dataset-store.ts`](../src/datasets/dataset-store.ts) to request
generation, list datasets, and request a download. The service-role key is used
only inside the Edge Function and must never be exposed to clients. If an upload
succeeds but metadata registration fails, the private orphan is logged by the
backend and is not exposed or overwritten.

## Basic auditing

The append-only `audit_events` table records actor, workspace, action, resource
type and ID, optional schema version, and database timestamp. Generation events
identify the schema version; download events identify the dataset. Normal
application roles cannot read, insert, update, or delete audit rows. The
controlled Edge Function writes an event after authorization and before
starting generation or returning download bytes; if the audit insert fails,
the request fails closed.

## Versioning and access

`create_schema` creates a schema and its first version atomically.
`create_schema_version` appends the next sequential version while locking the
schema row to avoid concurrent duplicate version numbers. A new version stores
both its definition and generation settings; prior versions cannot be updated
or deleted. Only workspace members can read or create schemas and versions.

The corresponding TypeScript data contracts are in
[`src/types/schema-format.ts`](../src/types/schema-format.ts); database
constraints are authoritative at runtime.
