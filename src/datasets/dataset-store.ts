import type { SupabaseClient } from '@supabase/supabase-js';
import type { Database, Tables } from '../types/database.types.js';

const DATASET_OPERATIONS_FUNCTION = 'dataset-operations';
const DEFAULT_PAGE_SIZE = 50;
const MAX_PAGE_SIZE = 100;

export type DatasetMetadata = Tables<'datasets'>;

export async function generateAndStoreDataset(
  client: SupabaseClient<Database>,
  request: {
    workspaceId: string;
    schemaId: string;
    schemaVersion: number;
    seed: number;
  },
): Promise<DatasetMetadata> {
  const { data, error } = await client.functions.invoke<DatasetMetadata>(
    DATASET_OPERATIONS_FUNCTION,
    {
      body: { action: 'generate', ...request },
    },
  );

  if (error) {
    throw new Error(`Dataset generation request failed: ${error.message}`, {
      cause: error,
    });
  }
  if (!data) {
    throw new Error('Dataset generation returned no metadata.');
  }

  return data;
}

export async function listDatasets(
  client: SupabaseClient<Database>,
  workspaceId: string,
  options: { limit?: number; offset?: number } = {},
): Promise<DatasetMetadata[]> {
  const limit = options.limit ?? DEFAULT_PAGE_SIZE;
  const offset = options.offset ?? 0;

  if (
    !Number.isSafeInteger(limit) ||
    limit < 1 ||
    limit > MAX_PAGE_SIZE ||
    !Number.isSafeInteger(offset) ||
    offset < 0
  ) {
    throw new RangeError(
      `Dataset pagination requires a limit from 1 to ${MAX_PAGE_SIZE} and a non-negative integer offset.`,
    );
  }

  const { data, error } = await client
    .from('datasets')
    .select('*')
    .eq('workspace_id', workspaceId)
    .order('created_at', { ascending: false })
    .order('id', { ascending: false })
    .range(offset, offset + limit - 1);

  if (error) {
    throw new Error(`Dataset listing failed: ${error.message}`);
  }

  return data;
}

export async function downloadDataset(
  client: SupabaseClient<Database>,
  datasetId: string,
): Promise<Blob> {
  const { data: file, error: downloadError } =
    await client.functions.invoke<Blob>(DATASET_OPERATIONS_FUNCTION, {
      body: { action: 'download', datasetId },
    });

  if (downloadError) {
    throw new Error(
      `Dataset download request failed: ${downloadError.message}`,
      {
        cause: downloadError,
      },
    );
  }
  if (!file) {
    throw new Error('Dataset download returned no file.');
  }

  return file;
}
