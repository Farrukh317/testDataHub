# Domain Model

This document describes the core domain concepts in TestDataHub and how they relate to each other. It focuses on real-world entities the system manages and the ownership rules between them.

The goal is to make responsibilities and boundaries explicit so the system remains understandable and predictable as it grows.

---

## Core Domains

### User

**Represents:** A human or system actor interacting with TestDataHub.

**Responsibilities:**

* Serves as an authentication identity
* Belongs to one or more workspaces
* Performs actions that must be auditable

**Key attributes:**

* id
* email
* status (active / inactive)

**Note:**
A user is not a tenant. Users can move between workspaces; tenants do not.

---

### Workspace (Tenant)

**Represents:** A company or team boundary and the foundation of multi-tenancy.

**Responsibilities:**

* Acts as the data isolation boundary
* Owns schemas, datasets, and jobs
* Serves as the billing unit in the future

**Key attributes:**

* id
* name
* environment (qa / staging / prod)
* created_at

**Note:**
Every query in the system should be scoped to a workspace, either implicitly or explicitly via workspace_id.

---

### Schema

**Represents:** A blueprint that defines how test data is generated.

**Responsibilities:**

* Defines the structure of generated data
* Enforces field rules and constraints
* Enables reproducible data generation

**Key attributes:**

* id
* workspace_id
* name
* created_at

**Important Note:**

Schemas are versioned over time and never overwritten.
Each schema belongs to a workspace; each immutable version records the
validated schema definition and generation settings needed for reproducibility.
See [Schema Format v1](./schema-format.md) for the initial supported definition
and generation-settings format.

---

### Schema Version

**Represents:** An immutable definition and reproducibility settings for a schema.

**Key attributes:**

* schema_id
* version (positive, sequential integer)
* schema_definition (JSON)
* generation_settings (JSON)
* created_by
* created_at

Versions cannot be updated or deleted. Changes create a new version, and
generation settings are recorded with every version.

---

### Dataset

**Represents:** A generated output produced from a schema and seed.

**Responsibilities:**

* References the schema and its version
* Tracks where the generated data is stored
* Records basic usage and size information

**Key attributes:**

* id
* workspace_id
* schema_id
* schema_version
* storage_path
* record_count
* checksum

**Note:**
The dataset entity stores metadata only. The actual data lives outside the database.

---

### Job

**Represents:** A long-running or asynchronous operation.

**Responsibilities:**

* Tracks progress of generation or masking work
* Enables retries and failure handling
* Provides visibility into background processing

**Key attributes:**

* id
* workspace_id
* type (generate / mask)
* status (pending / running / failed / completed)
* started_at
* finished_at

**Note:**
Jobs are a key mechanism for scaling the system safely.

---

### AuditLog

**Represents:** A record used for traceability and compliance.

**Responsibilities:**

* Records sensitive or important actions
* Answers who performed an action and when

**Key attributes:**

* id
* workspace_id
* actor_id
* action
* resource_type
* resource_id
* timestamp

Audit logs provide the foundation for trust and governance.

---

## Relationships

User ──< WorkspaceMember >── Workspace
Workspace ──< Schema
Schema ──< SchemaVersion
SchemaVersion ──< Dataset
Workspace ──< Job
Workspace ──< AuditLog

**Key rules:**

* Workspace is the root aggregate
* No entity exists outside a workspace
* Users access data only through workspace membership
* Workspace membership is stored in `workspace_members`; `admin` and `member` roles are scoped to each workspace
* Supabase Auth owns user identities; membership rows reference `auth.users`

Clear ownership hierarchy helps prevent data leaks and architectural drift.

---

## Dataset Versioning Approach

Datasets are treated as immutable.

* Each generation creates a new dataset version
* Existing versions are never modified
* Older versions remain available for reference

**Example:**

dataset_id: 42
versions:

* v1: schema v1, seed 123
* v2: schema v2, seed 123

This approach supports reproducibility, debugging, rollbacks, and stable CI runs.

The system should never overwrite test data.

---

## Storage Strategy

### Metadata (Database)

The database stores:

* Identifiers and relationships
* Status and lifecycle information
* Versions and storage paths

### Object Storage

Object storage holds:

* Generated datasets (JSON, CSV, SQL, etc.)

Separating metadata from large data files keeps the database fast and allows storage to scale independently.

