import { describe, expect, it } from 'vitest';
import { getSupabasePublicConfig } from '../src/lib/supabase-config.js';

describe('getSupabasePublicConfig', () => {
  it('trims and returns the public Supabase URL and anon key', () => {
    expect(
      getSupabasePublicConfig({
        SUPABASE_URL: ' http://localhost:54321/ ',
        SUPABASE_ANON_KEY: ' local-anon-key ',
      }),
    ).toEqual({
      url: 'http://localhost:54321',
      anonKey: 'local-anon-key',
    });
  });

  it('rejects a missing URL', () => {
    expect(() =>
      getSupabasePublicConfig({ SUPABASE_ANON_KEY: 'local-anon-key' }),
    ).toThrow('Missing SUPABASE_URL.');
  });

  it('rejects a missing anon key', () => {
    expect(() =>
      getSupabasePublicConfig({ SUPABASE_URL: 'http://localhost:54321' }),
    ).toThrow('Missing SUPABASE_ANON_KEY.');
  });

  it('rejects non-HTTP URLs', () => {
    expect(() =>
      getSupabasePublicConfig({
        SUPABASE_URL: 'file:///tmp/supabase',
        SUPABASE_ANON_KEY: 'local-anon-key',
      }),
    ).toThrow('SUPABASE_URL must be a valid HTTP or HTTPS URL.');
  });
});
