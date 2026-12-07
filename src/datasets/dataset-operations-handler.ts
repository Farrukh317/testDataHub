import type { SupabaseClient } from '@supabase/supabase-js';
import {
  generateDataset,
  MAX_SYNC_GENERATION_LIMITS,
  SynchronousGenerationLimitError,
  type SchemaVersionForGeneration,
} from '../generation/generator.ts';
import { calculateSha256 } from '../lib/sha256.ts';
import type {
  GenerationSettingsV1,
  SchemaDefinitionV1,
} from '../types/schema-format.ts';
import type { Database, Json } from '../types/database.types.ts';

const DATASET_BUCKET = 'generated-datasets';
const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const CORS_HEADERS = {
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Origin': '*',
};

type Client = SupabaseClient<Database>;
export type ClientRole = 'auth' | 'service';
export type DatasetClientFactory = (role: ClientRole) => Client;

class HttpError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

export function createDatasetOperationsHandler(
  createClientForRole: DatasetClientFactory,
): (request: Request) => Promise<Response> {
  return async (request) => {
    if (request.method === 'OPTIONS') {
      return new Response('ok', { headers: CORS_HEADERS });
    }
    if (request.method !== 'POST') {
      return jsonResponse({ error: 'Method not allowed.' }, 405);
    }

    try {
      const body: unknown = await request.json();
      if (!isRecord(body)) {
        throw new HttpError(400, 'A JSON object is required.');
      }

      const authorization = request.headers.get('authorization');
      const token = authorization?.match(/^Bearer\s+(.+)$/i)?.[1];
      if (!token) {
        throw new HttpError(401, 'Authentication is required.');
      }

      const authClient = createClientForRole('auth');
      const { data: userData, error: authError } =
        await authClient.auth.getUser(token);
      if (authError || !userData.user) {
        throw new HttpError(401, 'The supplied access token is invalid.');
      }

      const adminClient = createClientForRole('service');

      if (body.action === 'generate') {
        return await handleGeneration(adminClient, userData.user.id, body);
      }
      if (body.action === 'download') {
        return await handleDownload(adminClient, userData.user.id, body);
      }
      throw new HttpError(400, 'Unsupported dataset operation.');
    } catch (error) {
      if (error instanceof HttpError) {
        return jsonResponse({ error: error.message }, error.status);
      }
      if (error instanceof SynchronousGenerationLimitError) {
        return jsonResponse(
          {
            error: 'Generated dataset exceeds the synchronous function limit.',
          },
          413,
        );
      }

      console.error('Dataset operation failed.', error);
      return jsonResponse({ error: 'Dataset operation failed.' }, 500);
    }
  };
}

async function handleGeneration(
  client: Client,
  actorId: string,
  body: Record<string, unknown>,
): Promise<Response> {
  const workspaceId = requiredUuid(body.workspaceId, 'workspaceId');
  const schemaId = requiredUuid(body.schemaId, 'schemaId');
  const schemaVersion = requiredPositiveInteger(
    body.schemaVersion,
    'schemaVersion',
  );
  const seed = requiredSeed(body.seed);

  const { data: storedSchema, error: schemaError } = await client
    .from('schema_versions')
    .select(
      'workspace_id, schema_id, version, schema_definition, generation_settings',
    )
    .eq('workspace_id', workspaceId)
    .eq('schema_id', schemaId)
    .eq('version', schemaVersion)
    .maybeSingle();

  if (schemaError) {
    throw schemaError;
  }
  if (!storedSchema) {
    throw new HttpError(404, 'Schema version was not found.');
  }

  const generationSchema = parseGenerationSchema(storedSchema);
  await recordAuditEvent(client, {
    actorId,
    workspaceId,
    action: 'dataset.generate',
    resourceId: schemaId,
    resourceVersion: schemaVersion,
  });

  const dataset = generateDataset(generationSchema, seed);
  const bytes = new TextEncoder().encode(JSON.stringify(dataset));
  if (bytes.byteLength > MAX_SYNC_GENERATION_LIMITS.maxOutputBytes) {
    throw new HttpError(413, 'Generated dataset exceeds the storage limit.');
  }

  const datasetId = crypto.randomUUID();
  const storagePath = `${workspaceId}/${datasetId}.json`;
  const checksum = await calculateSha256(bytes);
  const { error: uploadError } = await client.storage
    .from(DATASET_BUCKET)
    .upload(storagePath, bytes, {
      contentType: 'application/json',
      upsert: false,
    });

  if (uploadError) {
    throw uploadError;
  }

  const { data: metadata, error: metadataError } = await client
    .from('datasets')
    .insert({
      checksum_sha256: checksum,
      created_by: actorId,
      format: 'json',
      generator_version: dataset.generator_version,
      id: datasetId,
      record_count: dataset.record_count,
      schema_id: schemaId,
      schema_version: schemaVersion,
      seed,
      storage_path: storagePath,
      workspace_id: workspaceId,
    })
    .select('*')
    .single();

  if (metadataError) {
    console.error(
      `Dataset metadata registration failed for private object "${storagePath}".`,
      metadataError,
    );
    throw metadataError;
  }

  return jsonResponse(metadata, 201);
}

async function handleDownload(
  client: Client,
  actorId: string,
  body: Record<string, unknown>,
): Promise<Response> {
  const datasetId = requiredUuid(body.datasetId, 'datasetId');
  const { data: metadata, error: metadataError } = await client
    .from('datasets')
    .select('*')
    .eq('id', datasetId)
    .maybeSingle();

  if (metadataError) {
    throw metadataError;
  }
  if (!metadata) {
    throw new HttpError(404, 'Dataset was not found.');
  }

  await recordAuditEvent(client, {
    actorId,
    workspaceId: metadata.workspace_id,
    action: 'dataset.download',
    resourceId: datasetId,
  });

  const { data: file, error: downloadError } = await client.storage
    .from(DATASET_BUCKET)
    .download(metadata.storage_path);

  if (downloadError) {
    throw downloadError;
  }

  const bytes = new Uint8Array(await file.arrayBuffer());
  if ((await calculateSha256(bytes)) !== metadata.checksum_sha256) {
    throw new Error(`Dataset "${datasetId}" failed checksum verification.`);
  }

  return new Response(bytes, {
    headers: {
      ...CORS_HEADERS,
      'Cache-Control': 'no-store',
      'Content-Disposition': `attachment; filename="dataset-${datasetId}.json"`,
      'Content-Type': 'application/octet-stream',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}

async function recordAuditEvent(
  client: Client,
  event: {
    actorId: string;
    workspaceId: string;
    action: 'dataset.generate' | 'dataset.download';
    resourceId: string;
    resourceVersion?: number;
  },
): Promise<void> {
  const args: Database['public']['Functions']['authorize_and_audit_dataset_request']['Args'] =
    {
      p_actor_id: event.actorId,
      p_workspace_id: event.workspaceId,
      p_action: event.action,
      p_resource_id: event.resourceId,
    };
  if (event.resourceVersion !== undefined) {
    args.p_resource_version = event.resourceVersion;
  }

  const { error } = await client.rpc('authorize_and_audit_dataset_request', {
    ...args,
  });

  if (error) {
    if (error.code === '42501' || error.code === 'P0002') {
      throw new HttpError(404, 'Resource was not found.');
    }
    throw error;
  }
}

function parseGenerationSchema(schema: {
  schema_id: string;
  version: number;
  schema_definition: Json;
  generation_settings: Json;
}): SchemaVersionForGeneration {
  if (
    !isSchemaDefinitionV1(schema.schema_definition) ||
    !isGenerationSettingsV1(schema.generation_settings)
  ) {
    throw new Error('Stored schema version has an unsupported format.');
  }

  return {
    schema_id: schema.schema_id,
    version: schema.version,
    schema_definition: schema.schema_definition,
    generation_settings: schema.generation_settings,
  };
}

function isSchemaDefinitionV1(value: unknown): value is SchemaDefinitionV1 {
  if (!isRecord(value) || value.format_version !== 1) {
    return false;
  }
  if (!Array.isArray(value.entities) || value.entities.length === 0) {
    return false;
  }
  return value.entities.every((entity) => {
    if (
      !isRecord(entity) ||
      typeof entity.name !== 'string' ||
      typeof entity.count !== 'number' ||
      !Array.isArray(entity.fields) ||
      entity.fields.length === 0
    ) {
      return false;
    }
    return entity.fields.every(isSchemaField);
  });
}

function isSchemaField(value: unknown): boolean {
  if (!isRecord(value) || typeof value.name !== 'string') {
    return false;
  }
  switch (value.type) {
    case 'string':
      return true;
    case 'integer':
    case 'number':
      return true;
    case 'enum':
      return Array.isArray(value.values);
    case 'boolean':
    case 'uuid':
    case 'email':
    case 'date':
      return true;
    default:
      return false;
  }
}

function isGenerationSettingsV1(value: unknown): value is GenerationSettingsV1 {
  return (
    isRecord(value) &&
    value.settings_version === 1 &&
    typeof value.seed === 'number' &&
    typeof value.generator_version === 'string' &&
    typeof value.locale === 'string' &&
    typeof value.time_zone === 'string'
  );
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function requiredUuid(value: unknown, name: string): string {
  if (typeof value !== 'string' || !UUID_PATTERN.test(value)) {
    throw new HttpError(400, `${name} must be a UUID.`);
  }
  return value;
}

function requiredPositiveInteger(value: unknown, name: string): number {
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 1) {
    throw new HttpError(400, `${name} must be a positive integer.`);
  }
  return value;
}

function requiredSeed(value: unknown): number {
  if (
    typeof value !== 'number' ||
    !Number.isInteger(value) ||
    value < -2_147_483_648 ||
    value > 2_147_483_647
  ) {
    throw new HttpError(400, 'seed must be a signed 32-bit integer.');
  }
  return value;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...CORS_HEADERS,
      'Content-Type': 'application/json',
    },
  });
}
