# MVP vs Future Scope

This document clearly defines **what TestDataHub will focus on first** and **what is intentionally postponed**. The goal is to control scope, ship something useful, and avoid building features before they are actually needed.

Scope control here is deliberate; not a lack of ambition.

---

## MVP (Phase 1)

These features form the **minimum usable version** of TestDataHub. Together, they solve real test data problems without overcomplicating the system.

### 1. Authentication & Workspaces

* Users can sign in
* Data is isolated per workspace (team or project)
* Basic access control is enforced

---

### 2. Schema-Based Data Generation

* Define schemas for entities (e.g. users, orders, payments)
* Generate data based on explicit structure, not random scripts

---

### 3. Seeded (Deterministic) Data

* Support seeds to generate repeatable datasets
* Ensure tests behave the same across runs and environments

---

### 4. Dataset Storage

* Generated datasets can be saved and reused
* Datasets have clear names and versions

---

### 5. Basic Audit Logs

* Track who generated or accessed a dataset
* Capture timestamp and workspace context

---

## Future Scope (Out of Scope for Now)

These ideas are valuable but **intentionally deferred** to keep the MVP focused and realistic.

### 1. UI-Heavy Dashboards

* Rich analytics, charts, and visual data exploration

---

### 2. AI-Based Data Generation

* LLM-driven or behavior-aware data creation

---

### 3. External Integrations

* Native integrations with third-party tools and platforms

---

### 4. Billing & Subscription Management

* Payments, plans, quotas, and invoicing

