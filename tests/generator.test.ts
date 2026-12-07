import { describe, expect, it } from 'vitest';
import {
  GENERATOR_VERSION,
  MAX_SYNC_GENERATION_LIMITS,
  SynchronousGenerationLimitError,
  UnsupportedGenerationError,
  generateDataset,
  type SchemaVersionForGeneration,
} from '../src/generation/generator.js';

const schemaVersion: SchemaVersionForGeneration = {
  schema_id: 'schema-123',
  version: 3,
  schema_definition: {
    format_version: 1,
    entities: [
      {
        name: 'users',
        count: 24,
        fields: [
          { name: 'name', type: 'string', min_length: 5, max_length: 16 },
          { name: 'age', type: 'integer', min: 18, max: 90 },
          { name: 'score', type: 'number', min: 0.5, max: 4.5 },
          { name: 'active', type: 'boolean' },
          { name: 'id', type: 'uuid' },
          { name: 'email', type: 'email' },
          { name: 'created_on', type: 'date' },
          { name: 'plan', type: 'enum', values: ['free', 'pro'] },
        ],
      },
    ],
  },
  generation_settings: {
    settings_version: 1,
    seed: 777,
    generator_version: '1.0.0',
    locale: 'en-US',
    time_zone: 'UTC',
  },
};

describe('generateDataset', () => {
  it('produces the same records for the same schema version and explicit seed', () => {
    const first = generateDataset(schemaVersion, 12345);
    const second = generateDataset(schemaVersion, 12345);

    expect(first).toEqual(second);
    expect(first.record_count).toBe(24);
    expect(first.schema_id).toBe(schemaVersion.schema_id);
    expect(first.schema_version).toBe(schemaVersion.version);
    expect(first.seed).toBe(12345);
    expect(first.generator_version).toBe(GENERATOR_VERSION);
    expect(first.generation_settings.seed).toBe(12345);
  });

  it('changes generated records when the explicit seed changes', () => {
    const first = generateDataset(schemaVersion, 12345);
    const second = generateDataset(schemaVersion, 54321);

    expect(first.entities).not.toEqual(second.entities);
  });

  it('generates values within the schema constraints', () => {
    const dataset = generateDataset(schemaVersion, 42);
    const users = dataset.entities[0]?.records;

    expect(users).toHaveLength(24);
    for (const user of users ?? []) {
      expect(user.name).toEqual(expect.any(String));
      expect((user.name as string).length).toBeGreaterThanOrEqual(5);
      expect((user.name as string).length).toBeLessThanOrEqual(16);
      expect(user.age).toBeGreaterThanOrEqual(18);
      expect(user.age).toBeLessThanOrEqual(90);
      expect(user.score).toBeGreaterThanOrEqual(0.5);
      expect(user.score).toBeLessThanOrEqual(4.5);
      expect(typeof user.active).toBe('boolean');
      expect(user.id).toMatch(
        /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i,
      );
      expect(user.email).toMatch(/@example\.invalid$/);
      expect(user.created_on).toMatch(/^\d{4}-\d{2}-\d{2}$/);
      expect(['free', 'pro']).toContain(user.plan);
    }
  });

  it('allows per-call limits but rejects requests above the configured record cap', () => {
    expect(
      generateDataset(schemaVersion, 5, { maxRecords: 24 }).record_count,
    ).toBe(24);
    expect(() => generateDataset(schemaVersion, 5, { maxRecords: 23 })).toThrow(
      SynchronousGenerationLimitError,
    );
  });

  it('rejects serialized output larger than the configured byte cap', () => {
    expect(() =>
      generateDataset(schemaVersion, 5, { maxOutputBytes: 512 }),
    ).toThrow(SynchronousGenerationLimitError);
  });

  it('enforces the hard synchronous limits', () => {
    expect(() =>
      generateDataset(schemaVersion, 5, {
        maxRecords: MAX_SYNC_GENERATION_LIMITS.maxRecords + 1,
      }),
    ).toThrow(SynchronousGenerationLimitError);
  });

  it('rejects invalid seeds and schema versions from unsupported generator versions', () => {
    expect(() => generateDataset(schemaVersion, 2 ** 31)).toThrow(
      UnsupportedGenerationError,
    );
    expect(() =>
      generateDataset(
        {
          ...schemaVersion,
          generation_settings: {
            ...schemaVersion.generation_settings,
            generator_version: '2.0.0',
          },
        },
        12345,
      ),
    ).toThrow(UnsupportedGenerationError);
  });

  it('rejects invalid field constraints before producing data', () => {
    const invalidNumericBounds: SchemaVersionForGeneration = {
      ...schemaVersion,
      schema_definition: {
        format_version: 1,
        entities: [
          {
            name: 'items',
            count: 1,
            fields: [{ name: 'quantity', type: 'integer', min: 10, max: 1 }],
          },
        ],
      },
    };
    const emptyEnum: SchemaVersionForGeneration = {
      ...schemaVersion,
      schema_definition: {
        format_version: 1,
        entities: [
          {
            name: 'items',
            count: 1,
            fields: [{ name: 'state', type: 'enum', values: [] }],
          },
        ],
      },
    };

    expect(() => generateDataset(invalidNumericBounds, 5)).toThrow(
      UnsupportedGenerationError,
    );
    expect(() => generateDataset(emptyEnum, 5)).toThrow(
      UnsupportedGenerationError,
    );
  });
});
