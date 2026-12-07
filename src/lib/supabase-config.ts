export interface SupabasePublicConfig {
  url: string;
  anonKey: string;
}

export function getSupabasePublicConfig(
  env: Readonly<Record<string, string | undefined>>,
): SupabasePublicConfig {
  const url = env.SUPABASE_URL?.trim();
  const anonKey = env.SUPABASE_ANON_KEY?.trim();

  if (!url) {
    throw new Error('Missing SUPABASE_URL.');
  }

  if (!anonKey) {
    throw new Error('Missing SUPABASE_ANON_KEY.');
  }

  let parsedUrl: URL;
  try {
    parsedUrl = new URL(url);
  } catch {
    throw new Error('SUPABASE_URL must be a valid HTTP or HTTPS URL.');
  }

  if (parsedUrl.protocol !== 'http:' && parsedUrl.protocol !== 'https:') {
    throw new Error('SUPABASE_URL must be a valid HTTP or HTTPS URL.');
  }

  return {
    url: parsedUrl.toString().replace(/\/$/, ''),
    anonKey,
  };
}
