export interface SchemaDefinitionV1 {
  format_version: 1;
  entities: EntityDefinitionV1[];
}

export interface EntityDefinitionV1 {
  name: string;
  count: number;
  fields: SchemaFieldV1[];
}

export type SchemaFieldV1 =
  | {
      name: string;
      type: 'string';
      min_length?: number;
      max_length?: number;
    }
  | {
      name: string;
      type: 'integer' | 'number';
      min?: number;
      max?: number;
    }
  | {
      name: string;
      type: 'enum';
      values: string[];
    }
  | {
      name: string;
      type: 'boolean' | 'uuid' | 'email' | 'date';
    };

export interface GenerationSettingsV1 {
  settings_version: 1;
  seed: number;
  generator_version: string;
  locale: string;
  time_zone: string;
}
