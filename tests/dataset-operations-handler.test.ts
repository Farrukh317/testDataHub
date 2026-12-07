import type { SupabaseClient } from '@supabase/supabase-js';
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  createDatasetOperationsHandler,
  type ClientRole,
} from '../src/datasets/dataset-operations-handler.js';
import type { DatasetMetadata } from '../src/datasets/dataset-store.js';
import { calculateSha256 } from '../src/lib/sha256.js';
import type { Database, Json } from '../src/types/database.types.js';

const actorId = '10000000-0000-0000-0000-000000000001';
const workspaceId = '30000000-0000-0000-0000-000000000001';
const schemaId = '20000000-0000-0000-0000-000000000001';
const datasetId = '40000000-0000-0000-0000-000000000001';

const schemaVersion = {
  workspace_id: workspaceId,
  schema_id: schemaId,
  version: 1,
  schema_definition: {
    format_version: 1 as const,
    entities: [
      {
        name: 'users',
        count: 2,
        fields: [{ name: 'active', type: 'boolean' as const }],
      },
    ],
  },
  generation_settings: {
    settings_version: 1 as const,
    seed: 1,
    generator_version: '1.0.0',
    locale: 'en-US',
    time_zone: 'UTC',
  },
};

type StoredSchema = {
  workspace_id: string;
  schema_id: string;
  version: number;
  schema_definition: Json;
  generation_settings: Json;
};

const datasetMetadata: DatasetMetadata = {
  id: datasetId,
  workspace_id: workspaceId,
  schema_id: schemaId,
  schema_version: 1,
  seed: 22,
  format: 'json',
  record_count: 2,
  checksum_sha256: 'a'.repeat(64),
  generator_version: '1.0.0',
  storage_path: `${workspaceId}/${datasetId}.json`,
  created_by: actorId,
  created_at: '2026-12-07T00:00:00.000Z',
};

interface HandlerOptions {
  authError?: { message: string } | null;
  schemaData?: StoredSchema | null;
  schemaError?: { message: string } | null;
  datasetData?: DatasetMetadata | null;
  auditError?: { code: string; message: string } | null;
  uploadError?: { message: string } | null;
  insertedMetadata?: DatasetMetadata | null;
  insertError?: { message: string } | null;
  downloadedText?: string;
  downloadError?: { message: string } | null;
}

function createHarness(options: HandlerOptions = {}) {
  const schemaQuery = {
    select: vi.fn().mockReturnThis(),
    eq: vi.fn().mockReturnThis(),
    maybeSingle: vi.fn().mockResolvedValue({
      data:
        options.schemaData === undefined ? schemaVersion : options.schemaData,
      error: options.schemaError ?? null,
    }),
  };
  const datasetQuery = {
    select: vi.fn().mockReturnThis(),
    eq: vi.fn().mockReturnThis(),
    maybeSingle: vi.fn().mockResolvedValue({
      data:
        options.datasetData === undefined
          ? datasetMetadata
          : options.datasetData,
      error: null,
    }),
    insert: vi.fn().mockReturnThis(),
    single: vi.fn().mockResolvedValue({
      data:
        options.insertedMetadata === undefined
          ? datasetMetadata
          : options.insertedMetadata,
      error: options.insertError ?? null,
    }),
  };
  const upload = vi.fn().mockResolvedValue({
    data: { path: datasetMetadata.storage_path },
    error: options.uploadError ?? null,
  });
  const download = vi.fn().mockResolvedValue({
    data: new Blob([options.downloadedText ?? '{"data":true}']),
    error: options.downloadError ?? null,
  });
  const adminClient = {
    from: vi.fn((table: string) =>
      table === 'schema_versions' ? schemaQuery : datasetQuery,
    ),
    rpc: vi.fn().mockResolvedValue({
      data: '70000000-0000-0000-0000-000000000001',
      error: options.auditError ?? null,
    }),
    storage: {
      from: vi.fn(() => ({ upload, download })),
    },
  };
  const authClient = {
    auth: {
      getUser: vi.fn().mockResolvedValue({
        data: {
          user: options.authError ? null : { id: actorId },
        },
        error: options.authError ?? null,
      }),
    },
  };
  const clientFactory = vi.fn((role: ClientRole) =>
    role === 'auth' ? authClient : adminClient,
  );
  const handler = createDatasetOperationsHandler(
    clientFactory as unknown as (role: ClientRole) => SupabaseClient<Database>,
  );

  return {
    handler,
    clientFactory,
    schemaQuery,
    datasetQuery,
    rpc: adminClient.rpc,
    upload,
    download,
  };
}

function post(body: unknown): Request {
  return new Request('http://localhost/functions/v1/dataset-operations', {
    method: 'POST',
    headers: { authorization: 'Bearer valid-test-token' },
    body: JSON.stringify(body),
  });
}

afterEach(() => {
  vi.restoreAllMocks();
});

describe('dataset operations Edge handler', () => {
  it('audits a member generation request before uploading and registering the result', async () => {
    const harness = createHarness();
    const response = await harness.handler(
      post({
        action: 'generate',
        workspaceId,
        schemaId,
        schemaVersion: 1,
        seed: 22,
      }),
    );

    expect(response.status).toBe(201);
    expect(harness.rpc).toHaveBeenCalledWith(
      'authorize_and_audit_dataset_request',
      {
        p_actor_id: actorId,
        p_workspace_id: workspaceId,
        p_action: 'dataset.generate',
        p_resource_id: schemaId,
        p_resource_version: 1,
      },
    );
    expect(harness.rpc.mock.invocationCallOrder[0]).toBeLessThan(
      harness.upload.mock.invocationCallOrder[0] ?? Number.POSITIVE_INFINITY,
    );
    expect(harness.upload).toHaveBeenCalledWith(
      expect.stringMatching(new RegExp(`^${workspaceId}/[0-9a-f-]+\\.json$`)),
      expect.any(Uint8Array),
      { contentType: 'application/json', upsert: false },
    );
    expect(harness.datasetQuery.insert).toHaveBeenCalledWith(
      expect.objectContaining({
        created_by: actorId,
        schema_id: schemaId,
        seed: 22,
        workspace_id: workspaceId,
      }),
    );
  });

  it('does not generate or upload when the atomic workspace authorization fails', async () => {
    const harness = createHarness({
      auditError: { code: '42501', message: 'not a member' },
    });

    const response = await harness.handler(
      post({
        action: 'generate',
        workspaceId,
        schemaId,
        schemaVersion: 1,
        seed: 22,
      }),
    );

    expect(response.status).toBe(404);
    expect(harness.rpc).toHaveBeenCalledOnce();
    expect(harness.upload).not.toHaveBeenCalled();
    expect(harness.datasetQuery.insert).not.toHaveBeenCalled();
  });

  it('fails generation closed when the audit service is unavailable', async () => {
    const harness = createHarness({
      auditError: { code: 'XX000', message: 'audit unavailable' },
    });

    const response = await harness.handler(
      post({
        action: 'generate',
        workspaceId,
        schemaId,
        schemaVersion: 1,
        seed: 22,
      }),
    );

    expect(response.status).toBe(500);
    expect(harness.upload).not.toHaveBeenCalled();
    expect(harness.datasetQuery.insert).not.toHaveBeenCalled();
  });

  it('returns 413 when the schema exceeds the synchronous output limit', async () => {
    const largeSchema: StoredSchema = {
      ...schemaVersion,
      schema_definition: {
        format_version: 1,
        entities: [
          {
            name: 'items',
            count: 1000,
            fields: [
              {
                name: 'description',
                type: 'string',
                min_length: 1500,
                max_length: 1500,
              },
            ],
          },
        ],
      },
    };
    const harness = createHarness({ schemaData: largeSchema });

    const response = await harness.handler(
      post({
        action: 'generate',
        workspaceId,
        schemaId,
        schemaVersion: 1,
        seed: 22,
      }),
    );

    expect(response.status).toBe(413);
    expect(harness.rpc).toHaveBeenCalledOnce();
    expect(harness.upload).not.toHaveBeenCalled();
    expect(harness.datasetQuery.insert).not.toHaveBeenCalled();
  });

  it('returns 413 when the schema exceeds the synchronous record limit', async () => {
    const largeSchema: StoredSchema = {
      ...schemaVersion,
      schema_definition: {
        format_version: 1,
        entities: [
          {
            name: 'items',
            count: 1001,
            fields: [{ name: 'active', type: 'boolean' }],
          },
        ],
      },
    };
    const harness = createHarness({ schemaData: largeSchema });

    const response = await harness.handler(
      post({
        action: 'generate',
        workspaceId,
        schemaId,
        schemaVersion: 1,
        seed: 22,
      }),
    );

    expect(response.status).toBe(413);
    expect(harness.rpc).toHaveBeenCalledOnce();
    expect(harness.upload).not.toHaveBeenCalled();
    expect(harness.datasetQuery.insert).not.toHaveBeenCalled();
  });

  it('rejects invalid seeds before reading schema data or writing audit events', async () => {
    const harness = createHarness();

    const response = await harness.handler(
      post({
        action: 'generate',
        workspaceId,
        schemaId,
        schemaVersion: 1,
        seed: 2 ** 31,
      }),
    );

    expect(response.status).toBe(400);
    expect(harness.schemaQuery.maybeSingle).not.toHaveBeenCalled();
    expect(harness.rpc).not.toHaveBeenCalled();
  });

  it('rejects invalid access tokens before creating the privileged client', async () => {
    const harness = createHarness({
      authError: { message: 'invalid token' },
    });

    const response = await harness.handler(
      post({ action: 'download', datasetId }),
    );

    expect(response.status).toBe(401);
    expect(harness.clientFactory).toHaveBeenCalledOnce();
    expect(harness.clientFactory).toHaveBeenCalledWith('auth');
    expect(harness.rpc).not.toHaveBeenCalled();
  });

  it('authorizes and audits a download before fetching and returning file bytes', async () => {
    const fileContent = '{"users":[{"active":true}]}';
    const checksum = await calculateSha256(
      new TextEncoder().encode(fileContent),
    );
    const harness = createHarness({
      datasetData: { ...datasetMetadata, checksum_sha256: checksum },
      downloadedText: fileContent,
    });

    const response = await harness.handler(
      post({ action: 'download', datasetId }),
    );

    expect(response.status).toBe(200);
    expect(response.headers.get('content-type')).toBe(
      'application/octet-stream',
    );
    expect(response.headers.get('cache-control')).toBe('no-store');
    expect(await response.text()).toBe(fileContent);
    expect(harness.rpc).toHaveBeenCalledWith(
      'authorize_and_audit_dataset_request',
      {
        p_actor_id: actorId,
        p_workspace_id: workspaceId,
        p_action: 'dataset.download',
        p_resource_id: datasetId,
      },
    );
    expect(harness.rpc.mock.invocationCallOrder[0]).toBeLessThan(
      harness.download.mock.invocationCallOrder[0] ?? Number.POSITIVE_INFINITY,
    );
  });

  it('fails closed without downloading when the audit insert is rejected', async () => {
    const harness = createHarness({
      auditError: { code: '42501', message: 'not authorized' },
    });

    const response = await harness.handler(
      post({ action: 'download', datasetId }),
    );

    expect(response.status).toBe(404);
    expect(harness.download).not.toHaveBeenCalled();
  });

  it('returns an error when the stored object cannot be downloaded', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const harness = createHarness({
      downloadError: { message: 'storage unavailable' },
    });

    const response = await harness.handler(
      post({ action: 'download', datasetId }),
    );

    expect(response.status).toBe(500);
    expect(harness.rpc).toHaveBeenCalledOnce();
    expect(await response.json()).toEqual({
      error: 'Dataset operation failed.',
    });
  });

  it('rejects corrupt object bytes after recording the authorized download', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const harness = createHarness({
      datasetData: { ...datasetMetadata, checksum_sha256: '0'.repeat(64) },
      downloadedText: '{"tampered":true}',
    });

    const response = await harness.handler(
      post({ action: 'download', datasetId }),
    );

    expect(response.status).toBe(500);
    expect(harness.rpc).toHaveBeenCalledOnce();
  });

  it('records an authorized request but does not publish an object after upload failure', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const harness = createHarness({
      uploadError: { message: 'storage unavailable' },
    });

    const response = await harness.handler(
      post({
        action: 'generate',
        workspaceId,
        schemaId,
        schemaVersion: 1,
        seed: 22,
      }),
    );

    expect(response.status).toBe(500);
    expect(harness.rpc).toHaveBeenCalledOnce();
    expect(harness.datasetQuery.insert).not.toHaveBeenCalled();
  });

  it('reports metadata persistence failure after upload without claiming success', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const harness = createHarness({
      insertError: { message: 'database unavailable' },
      insertedMetadata: null,
    });

    const response = await harness.handler(
      post({
        action: 'generate',
        workspaceId,
        schemaId,
        schemaVersion: 1,
        seed: 22,
      }),
    );

    expect(response.status).toBe(500);
    expect(harness.upload).toHaveBeenCalledOnce();
    expect(harness.datasetQuery.insert).toHaveBeenCalledOnce();
    expect(await response.json()).toEqual({
      error: 'Dataset operation failed.',
    });
  });

  it('returns not found without auditing when the dataset does not exist', async () => {
    const harness = createHarness({ datasetData: null });

    const response = await harness.handler(
      post({ action: 'download', datasetId }),
    );

    expect(response.status).toBe(404);
    expect(harness.rpc).not.toHaveBeenCalled();
    expect(harness.download).not.toHaveBeenCalled();
  });
});
