import { createClient } from '@supabase/supabase-js';
import type { Database } from '../../../src/types/database.types.ts';
import { createDatasetOperationsHandler } from '../../../src/datasets/dataset-operations-handler.ts';

Deno.serve(
  createDatasetOperationsHandler((role) => {
    const url = Deno.env.get('SUPABASE_URL');
    const key =
      role === 'auth'
        ? Deno.env.get('SUPABASE_ANON_KEY')
        : Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

    if (!url || !key) {
      throw new Error('Supabase function environment is incomplete.');
    }

    return createClient<Database>(url, key, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
  }),
);
