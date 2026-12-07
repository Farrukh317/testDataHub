import { Faker, allLocales, en } from '@faker-js/faker';
import type {
  GenerationSettingsV1,
  SchemaDefinitionV1,
  SchemaFieldV1,
} from '../types/schema-format.ts';

export const GENERATOR_VERSION = '1.0.0' as const;

export const DEFAULT_SYNC_GENERATION_LIMITS = {
  maxRecords: 1_000,
  maxOutputBytes: 1_048_576,
} as const;

export const MAX_SYNC_GENERATION_LIMITS = {
  maxRecords: 5_000,
  maxOutputBytes: 5_242_880,
} as const;

export interface GenerationLimits {
  maxRecords: number;
  maxOutputBytes: number;
}

export interface SchemaVersionForGeneration {
  schema_id: string;
  version: number;
  schema_definition: SchemaDefinitionV1;
  generation_settings: GenerationSettingsV1;
}

export type GeneratedValue = string | number | boolean;
export type GeneratedRecord = Record<string, GeneratedValue>;

export interface GeneratedEntity {
  name: string;
  records: GeneratedRecord[];
}

export interface GeneratedDataset {
  schema_id: string;
  schema_version: number;
  generator_version: typeof GENERATOR_VERSION;
  seed: number;
  record_count: number;
  generation_settings: GenerationSettingsV1;
  entities: GeneratedEntity[];
}

export class SynchronousGenerationLimitError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'SynchronousGenerationLimitError';
  }
}

export class UnsupportedGenerationError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'UnsupportedGenerationError';
  }
}

export function generateDataset(
  schemaVersion: SchemaVersionForGeneration,
  seed: number,
  requestedLimits: Partial<GenerationLimits> = {},
): GeneratedDataset {
  validateGenerationRequest(schemaVersion, seed);
  const limits = resolveLimits(requestedLimits);
  const totalRecords = schemaVersion.schema_definition.entities.reduce(
    (total, entity) => total + entity.count,
    0,
  );

  if (totalRecords > limits.maxRecords) {
    throw new SynchronousGenerationLimitError(
      `Requested ${totalRecords} records; the synchronous limit is ${limits.maxRecords}.`,
    );
  }

  const settings = schemaVersion.generation_settings;
  const faker = createFaker(settings.locale, seed);
  const dateFormatter = createDateFormatter(settings.time_zone);
  const textEncoder = new TextEncoder();
  const generatedEntities: GeneratedEntity[] = [];
  let estimatedDataBytes = 0;

  for (const entity of schemaVersion.schema_definition.entities) {
    const records: GeneratedRecord[] = [];

    for (let index = 0; index < entity.count; index += 1) {
      const record: GeneratedRecord = {};
      for (const field of entity.fields) {
        record[field.name] = generateValue(field, faker, dateFormatter);
      }

      estimatedDataBytes += textEncoder.encode(
        JSON.stringify(record),
      ).byteLength;
      if (estimatedDataBytes > limits.maxOutputBytes) {
        throw new SynchronousGenerationLimitError(
          `Generated records exceed the synchronous output limit of ${limits.maxOutputBytes} bytes.`,
        );
      }
      records.push(record);
    }

    generatedEntities.push({ name: entity.name, records });
  }

  const dataset: GeneratedDataset = {
    schema_id: schemaVersion.schema_id,
    schema_version: schemaVersion.version,
    generator_version: GENERATOR_VERSION,
    seed,
    record_count: totalRecords,
    generation_settings: {
      ...settings,
      seed,
      generator_version: GENERATOR_VERSION,
    },
    entities: generatedEntities,
  };

  if (
    textEncoder.encode(JSON.stringify(dataset)).byteLength >
    limits.maxOutputBytes
  ) {
    throw new SynchronousGenerationLimitError(
      `Generated dataset metadata and records exceed the synchronous output limit of ${limits.maxOutputBytes} bytes.`,
    );
  }

  return dataset;
}

function validateGenerationRequest(
  schemaVersion: SchemaVersionForGeneration,
  seed: number,
): void {
  if (
    !Number.isInteger(seed) ||
    seed < -2_147_483_648 ||
    seed > 2_147_483_647
  ) {
    throw new UnsupportedGenerationError(
      'The generation seed must be a signed 32-bit integer.',
    );
  }

  if (
    !schemaVersion.schema_id ||
    !Number.isSafeInteger(schemaVersion.version) ||
    schemaVersion.version < 1 ||
    schemaVersion.schema_definition.format_version !== 1 ||
    schemaVersion.generation_settings.settings_version !== 1
  ) {
    throw new UnsupportedGenerationError(
      'The supplied schema version or format is invalid or unsupported.',
    );
  }

  if (
    schemaVersion.generation_settings.generator_version !== GENERATOR_VERSION
  ) {
    throw new UnsupportedGenerationError(
      `Generator version ${schemaVersion.generation_settings.generator_version} is not supported; this runtime supports ${GENERATOR_VERSION}.`,
    );
  }

  if (schemaVersion.schema_definition.entities.length === 0) {
    throw new UnsupportedGenerationError(
      'A schema must contain at least one entity.',
    );
  }

  for (const entity of schemaVersion.schema_definition.entities) {
    if (
      !Number.isSafeInteger(entity.count) ||
      entity.count < 1 ||
      entity.fields.length === 0
    ) {
      throw new UnsupportedGenerationError(
        `Entity "${entity.name}" has an invalid record count or no fields.`,
      );
    }

    for (const field of entity.fields) {
      validateField(field);
    }
  }
}

function validateField(field: SchemaFieldV1): void {
  if (field.type === 'integer' || field.type === 'number') {
    const { min, max } = resolveNumericBounds(field);
    if (field.type === 'integer') {
      if (
        !Number.isSafeInteger(min) ||
        !Number.isSafeInteger(max) ||
        max - min > Number.MAX_SAFE_INTEGER
      ) {
        throw new UnsupportedGenerationError(
          `Integer bounds for field "${field.name}" must be safely representable.`,
        );
      }
    } else if (
      !Number.isFinite(min) ||
      !Number.isFinite(max) ||
      max - min > Number.MAX_SAFE_INTEGER
    ) {
      throw new UnsupportedGenerationError(
        `Number bounds for field "${field.name}" must be finite and safely representable.`,
      );
    }
  } else if (field.type === 'string') {
    const minLength = field.min_length ?? 0;
    const maxLength = field.max_length ?? Math.max(minLength, 32);
    if (
      !Number.isSafeInteger(minLength) ||
      !Number.isSafeInteger(maxLength) ||
      minLength < 0 ||
      maxLength > 10_000 ||
      minLength > maxLength
    ) {
      throw new UnsupportedGenerationError(
        `String length bounds for field "${field.name}" are invalid.`,
      );
    }
  } else if (field.type === 'enum') {
    if (
      field.values.length === 0 ||
      field.values.some((value) => value.length === 0)
    ) {
      throw new UnsupportedGenerationError(
        `Enum field "${field.name}" must have non-empty values.`,
      );
    }
  }
}

function resolveNumericBounds(
  field: Extract<SchemaFieldV1, { type: 'integer' | 'number' }>,
): { min: number; max: number } {
  const defaultMin = 0;
  const defaultMax = 1_000;
  const min =
    field.min ??
    (field.max !== undefined && field.max < defaultMin
      ? field.max
      : defaultMin);
  const max =
    field.max ??
    (field.min !== undefined && field.min > defaultMax
      ? field.min
      : defaultMax);

  if (min > max) {
    throw new UnsupportedGenerationError(
      `Minimum cannot exceed maximum for field "${field.name}".`,
    );
  }

  return { min, max };
}

function resolveLimits(requested: Partial<GenerationLimits>): GenerationLimits {
  const limits = {
    maxRecords:
      requested.maxRecords ?? DEFAULT_SYNC_GENERATION_LIMITS.maxRecords,
    maxOutputBytes:
      requested.maxOutputBytes ?? DEFAULT_SYNC_GENERATION_LIMITS.maxOutputBytes,
  };

  if (
    !Number.isSafeInteger(limits.maxRecords) ||
    limits.maxRecords < 1 ||
    limits.maxRecords > MAX_SYNC_GENERATION_LIMITS.maxRecords ||
    !Number.isSafeInteger(limits.maxOutputBytes) ||
    limits.maxOutputBytes < 1 ||
    limits.maxOutputBytes > MAX_SYNC_GENERATION_LIMITS.maxOutputBytes
  ) {
    throw new SynchronousGenerationLimitError(
      `Synchronous limits must be between 1 and ${MAX_SYNC_GENERATION_LIMITS.maxRecords} records and between 1 and ${MAX_SYNC_GENERATION_LIMITS.maxOutputBytes} bytes.`,
    );
  }

  return limits;
}

function createFaker(locale: string, seed: number): Faker {
  const localeKey = locale.replaceAll('-', '_').toLowerCase();
  const localeEntry = Object.entries(allLocales).find(
    ([key]) => key.toLowerCase() === localeKey,
  );

  if (!localeEntry) {
    throw new UnsupportedGenerationError(
      `Locale "${locale}" is not available in the pinned Faker data library.`,
    );
  }

  const localeDefinition = localeEntry[1];
  const faker = new Faker({
    locale: localeDefinition === en ? [en] : [localeDefinition, en],
  });
  faker.seed(seed);
  return faker;
}

function createDateFormatter(timeZone: string): Intl.DateTimeFormat {
  try {
    return new Intl.DateTimeFormat('en-US', {
      day: '2-digit',
      month: '2-digit',
      timeZone,
      year: 'numeric',
    });
  } catch {
    throw new UnsupportedGenerationError(
      `Time zone "${timeZone}" is not supported by this runtime.`,
    );
  }
}

function generateValue(
  field: SchemaFieldV1,
  faker: Faker,
  dateFormatter: Intl.DateTimeFormat,
): GeneratedValue {
  switch (field.type) {
    case 'string':
      return generateString(field, faker);
    case 'integer': {
      const { min, max } = resolveNumericBounds(field);
      return faker.number.int({ min, max });
    }
    case 'number': {
      const { min, max } = resolveNumericBounds(field);
      if (min === max) {
        return min;
      }
      const fraction = faker.number.float({
        fractionDigits: 10,
        max: 1,
        min: 0,
      });
      return Math.min(max, min + fraction * (max - min));
    }
    case 'boolean':
      return faker.datatype.boolean();
    case 'uuid':
      return faker.string.uuid();
    case 'email': {
      const exampleEmail = faker.internet.exampleEmail();
      const localPart = exampleEmail.slice(0, exampleEmail.lastIndexOf('@'));
      return `${localPart}@example.invalid`;
    }
    case 'date':
      return formatDate(
        faker.date.between({
          from: new Date('2000-01-01T00:00:00.000Z'),
          to: new Date('2035-12-31T23:59:59.999Z'),
        }),
        dateFormatter,
      );
    case 'enum':
      return faker.helpers.arrayElement(field.values);
  }
}

function generateString(
  field: Extract<SchemaFieldV1, { type: 'string' }>,
  faker: Faker,
): string {
  const minLength = field.min_length ?? 0;
  const maxLength = field.max_length ?? Math.max(minLength, 32);
  const targetLength = faker.number.int({ min: minLength, max: maxLength });
  const characters: string[] = [];

  while (characters.length < targetLength) {
    if (characters.length > 0) {
      characters.push(' ');
    }
    characters.push(...Array.from(faker.lorem.word()));
  }

  return characters.slice(0, targetLength).join('');
}

function formatDate(date: Date, formatter: Intl.DateTimeFormat): string {
  const parts = formatter.formatToParts(date);
  const year = parts.find((part) => part.type === 'year')?.value;
  const month = parts.find((part) => part.type === 'month')?.value;
  const day = parts.find((part) => part.type === 'day')?.value;

  if (!year || !month || !day) {
    throw new Error('The date formatter returned an incomplete date.');
  }

  return `${year.padStart(4, '0')}-${month}-${day}`;
}
