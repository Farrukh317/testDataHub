import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import {
  downloadDataset,
  generateAndStoreDataset,
  listDatasets,
  type DatasetMetadata,
} from '../src/datasets/dataset-store.js';
import type { GeneratedDataset } from '../src/generation/generator.js';
import { calculateSha256 } from '../src/lib/sha256.js';
import type { Database } from '../src/types/database.types.js';

const generatedDataset: GeneratedDataset = {
  schema_id: '20000000-0000-0000-0000-000000000001',
  schema_version: 1,
  generator_version: '1.0.0',
  seed: 42,
  record_count: 1,
  generation_settings: {
    settings_version: 1,
    seed: 42,
    generator_version: '1.0.0',
    locale: 'en-US',
    time_zone: 'UTC',
  },
  entities: [{ name: 'users', records: [{ id: 'user-1' }] }],
};

const datasetMetadata: DatasetMetadata = {
  id: '40000000-0000-0000-0000-000000000001',
  workspace_id: '30000000-0000-0000-0000-000000000001',
  schema_id: generatedDataset.schema_id,
  schema_version: generatedDataset.schema_version,
  seed: generatedDataset.seed,
  format: 'json',
  record_count: generatedDataset.record_count,
  checksum_sha256: 'a'.repeat(64),
  generator_version: generatedDataset.generator_version,
  storage_path:
    '30000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001.json',
  created_by: '10000000-0000-0000-0000-000000000001',
  created_at: '2026-12-07T00:00:00.000Z',
};

describe('dataset operations', () => {
  it('calculates a SHA-256 checksum for stored bytes', async () => {
    const checksum = await calculateSha256(new TextEncoder().encode('abc'));

    expect(checksum).toBe(
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  it('requests generation and storage through the controlled backend', async () => {
    const functions = {
      invoke: vi.fn().mockResolvedValue({ data: datasetMetadata, error: null }),
    };
    const client = {
      functions,
    } as unknown as SupabaseClient<Database>;
    const request = {
      workspaceId: datasetMetadata.workspace_id,
      schemaId: generatedDataset.schema_id,
      schemaVersion: generatedDataset.schema_version,
      seed: generatedDataset.seed,
    };

    await expect(generateAndStoreDataset(client, request)).resolves.toEqual(
      datasetMetadata,
    );
    expect(functions.invoke).toHaveBeenCalledWith('dataset-operations', {
      body: { action: 'generate', ...request },
    });
  });

  it('lists datasets by workspace with stable paginated ordering', async () => {
    const query = {
      select: vi.fn().mockReturnThis(),
      eq: vi.fn().mockReturnThis(),
      order: vi.fn().mockReturnThis(),
      range: vi
        .fn()
        .mockResolvedValue({ data: [datasetMetadata], error: null }),
    };
    const client = {
      from: vi.fn(() => query),
    } as unknown as SupabaseClient<Database>;

    await expect(
      listDatasets(client, datasetMetadata.workspace_id, {
        limit: 10,
        offset: 20,
      }),
    ).resolves.toEqual([datasetMetadata]);

    expect(query.eq).toHaveBeenCalledWith(
      'workspace_id',
      datasetMetadata.workspace_id,
    );
    expect(query.range).toHaveBeenCalledWith(20, 29);
  });

  it('downloads files only through the controlled backend', async () => {
    const serialized = JSON.stringify(generatedDataset);
    const functions = {
      invoke: vi.fn().mockResolvedValue({
        data: new Blob([serialized], { type: 'application/octet-stream' }),
        error: null,
      }),
    };
    const client = {
      functions,
    } as unknown as SupabaseClient<Database>;

    const downloaded = await downloadDataset(client, datasetMetadata.id);
    expect(await downloaded.text()).toBe(serialized);
    expect(functions.invoke).toHaveBeenCalledWith('dataset-operations', {
      body: { action: 'download', datasetId: datasetMetadata.id },
    });
  });
});
