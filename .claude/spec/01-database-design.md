# AILabCollaborationPlatform

**Prototype Database Design Specification**

| Item | Value |
| --- | --- |
| Status | Prototype design |
| Database | PostgreSQL 15+ (tested on 16) |
| Size | 16 tables, 2 views, no triggers |
| Schema file | `schema_prototype.sql` |
| Date | 2026-12-18 |

---

## 1. Purpose

The database stores lab experiments so that:

1. any experimental parameter can be added **without changing the schema**;
2. users work in **lab-scoped roles** with a draft → review → approve process;
3. **CSV/Excel uploads** become structured records;
4. an **AI agent** answers questions from approved data and can be **benchmarked**.

This prototype keeps everything needed to demonstrate those goals and leaves production hardening for later (§10).

### Requirement coverage

| # | Requirement | Tables |
| --- | --- | --- |
| 1 | Experimental database | labs, lab_machines, experiments, experiment_runs, run_parameters |
| 2 | User management | users, roles, user_roles, run_reviews, audit_logs |
| 3 | Dynamic data management | parameter_definitions, parameter_aliases, run_parameters |
| 4 | Data ingestion | ingestion_jobs |
| 5 | Web interface | All tables + `v_run_parameter_values` |
| 6 | AI agent / Q&A | ai_queries, `v_ai_approved_values` |
| 7 | AI benchmarking | benchmark_questions, benchmark_results |

---

## 2. Design principles

1. **Parameters are rows, not columns** (Entity-Attribute-Value pattern). A new parameter is a new row in `parameter_definitions`.
2. **Lab names map to standard names.** `parameter_aliases` translates each lab's column headers.
3. **Values are typed and traceable.** Numbers are stored in the standard unit (`value_numeric`), and the original value and unit are kept (`raw_value`, `raw_unit`).
4. **The database enforces structure; the API enforces behaviour.** Keys, uniqueness and status checks are in the database. Rules that depend on the logged-in user are in the API (§7).
5. **The AI reads only approved data**, through a view, with a read-only account.

---

## 3. Modules

| Module | Tables |
| --- | --- |
| Organisation | labs, lab_machines |
| Users and roles | users, roles, user_roles |
| Dynamic parameters | parameter_definitions, parameter_aliases |
| Experiments and results | experiments, experiment_runs, run_parameters, run_reviews |
| Ingestion | ingestion_jobs |
| Audit | audit_logs |
| AI | ai_queries, benchmark_questions, benchmark_results |

---

## 4. Entity-relationship diagram

```mermaid
erDiagram
    LABS ||--o{ LAB_MACHINES : contains
    LABS ||--o{ EXPERIMENTS : hosts
    LABS ||--o{ USER_ROLES : scopes
    LABS ||--o{ PARAMETER_ALIASES : "lab-specific names"
    LABS ||--o{ INGESTION_JOBS : receives
    USERS ||--o{ USER_ROLES : assigned
    ROLES ||--o{ USER_ROLES : grants
    USERS ||--o{ EXPERIMENTS : owns
    EXPERIMENTS ||--o{ EXPERIMENT_RUNS : has
    LAB_MACHINES ||--o{ EXPERIMENT_RUNS : "used for"
    USERS ||--o{ EXPERIMENT_RUNS : submits
    EXPERIMENT_RUNS ||--o{ RUN_PARAMETERS : contains
    EXPERIMENT_RUNS ||--o{ RUN_REVIEWS : "reviewed in"
    USERS ||--o{ RUN_REVIEWS : reviews
    PARAMETER_DEFINITIONS ||--o{ PARAMETER_ALIASES : has
    PARAMETER_DEFINITIONS ||--o{ RUN_PARAMETERS : defines
    USERS ||--o{ INGESTION_JOBS : uploads
    EXPERIMENTS |o--o{ INGESTION_JOBS : "target of"
    INGESTION_JOBS |o--o{ EXPERIMENT_RUNS : creates
    USERS |o--o{ AUDIT_LOGS : generates
    USERS ||--o{ AI_QUERIES : asks
    BENCHMARK_QUESTIONS ||--o{ BENCHMARK_RESULTS : "scored in"

    LABS {
        uuid id PK
        text code UK
        text lab_name UK
    }
    LAB_MACHINES {
        uuid id PK
        uuid lab_id FK
        text machine_name
        text status
    }
    USERS {
        uuid id PK
        text name
        citext email UK
        text password_hash
        boolean is_active
    }
    ROLES {
        smallint id PK
        text name UK
    }
    USER_ROLES {
        uuid id PK
        uuid user_id FK
        smallint role_id FK
        uuid lab_id FK "null = all labs"
    }
    PARAMETER_DEFINITIONS {
        uuid id PK
        text name UK
        text display_name
        text category
        text data_type
        text standard_unit
        text description
        boolean is_active
    }
    PARAMETER_ALIASES {
        uuid id PK
        uuid parameter_id FK
        uuid lab_id FK "null = all labs"
        citext source_name
        text source_unit
    }
    EXPERIMENTS {
        uuid id PK
        uuid lab_id FK
        text name
        text process_type
        text description
        uuid created_by FK
    }
    EXPERIMENT_RUNS {
        uuid id PK
        uuid experiment_id FK
        uuid machine_id FK
        int run_number
        text status
        uuid ingestion_job_id FK
        uuid created_by FK
        timestamptz submitted_at
    }
    RUN_PARAMETERS {
        uuid id PK
        uuid run_id FK
        uuid parameter_id FK
        numeric value_numeric
        text value_text
        text raw_value
        text raw_unit
    }
    RUN_REVIEWS {
        uuid id PK
        uuid run_id FK
        uuid reviewer_id FK
        text decision
        text comment
    }
    INGESTION_JOBS {
        uuid id PK
        uuid lab_id FK
        uuid experiment_id FK
        uuid uploaded_by FK
        text file_name
        text checksum_sha256
        text status
        jsonb column_mapping
        jsonb errors
    }
    AUDIT_LOGS {
        bigint id PK
        uuid user_id FK
        text action
        text entity_type
        uuid entity_id
        jsonb old_data
        jsonb new_data
    }
    AI_QUERIES {
        uuid id PK
        uuid user_id FK
        text question
        text generated_sql
        text answer
        uuid_array source_run_ids
        text model_name
    }
    BENCHMARK_QUESTIONS {
        uuid id PK
        text question
        text expected_answer
        text answer_type
        numeric numeric_tolerance
    }
    BENCHMARK_RESULTS {
        uuid id PK
        uuid question_id FK
        text model_name
        text prompt_version
        numeric score
        boolean is_correct "generated"
        text failure_category
    }
```

---

## 5. Table specifications

Key legend: **PK** primary key · **FK** foreign key · **UK** unique · **NN** not null. Every table also has `created_at timestamptz NN` unless noted.

### 5.1 Organisation

#### `labs`: one row per physical laboratory

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| code | text | NN, UK | `LAB-A` |
| lab_name | text | NN, UK | `Plasma Etching` |

#### `lab_machines`: equipment per lab

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| lab_id | uuid | NN, FK → labs | |
| machine_name | text | NN | `ICP-Etcher-01` |
| status | text | NN, `available` / `maintenance` / `retired` | Only available machines can be selected |

UK `(lab_id, machine_name)`.

### 5.2 Users and roles

#### `users`: login identity

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| name | text | NN | |
| email | citext | NN, UK | Case-insensitive |
| password_hash | text | NN | Hashed by the API (e.g. bcrypt) |
| is_active | boolean | NN, default true | `false` = deactivated, history kept |

#### `roles`: the four job roles

| Column | Type | Constraints |
| --- | --- | --- |
| id | smallint | PK |
| name | text | NN, UK |

Seed: 1 Admin, 2 Researcher, 3 Reviewer, 4 Viewer. What each role may do is defined in code (§7.1). No `created_at`.

#### `user_roles`: who has which role in which lab

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| user_id | uuid | NN, FK → users (cascade) | |
| role_id | smallint | NN, FK → roles | |
| lab_id | uuid | FK → labs | NULL = all labs (Admin) |

UK `(user_id, role_id, lab_id)`, with NULLs treated as equal, so the same grant can't be added twice. No `created_at`.

### 5.3 Dynamic parameters

#### `parameter_definitions`: master list of standard parameters

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| name | text | NN, UK | `chamber_pressure` |
| display_name | text | NN | `Chamber Pressure` |
| category | text | NN, `process_condition` / `measurement_result` | Input or result |
| data_type | text | NN, `numeric` / `text` | |
| standard_unit | text | only if numeric | `Pa` |
| description | text | | Also used by the AI as a data dictionary |
| is_active | boolean | NN, default true | |

#### `parameter_aliases`: lab-specific column names

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| parameter_id | uuid | NN, FK → parameter_definitions (cascade) | |
| lab_id | uuid | FK → labs | NULL = all labs |
| source_name | citext | NN | `Druck (mTorr)` |
| source_unit | text | | `mTorr` |

UK `(lab_id, source_name)`, with NULLs treated as equal. No `created_at`.

### 5.4 Experiments and results

#### `experiments`: a study that groups runs

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| lab_id | uuid | NN, FK → labs | |
| name | text | NN | `SiO2 etch rate vs RF power` |
| process_type | text | | `Plasma Etching` |
| description | text | | |
| created_by | uuid | NN, FK → users | Record owner |
| updated_at | timestamptz | NN | |

#### `experiment_runs`: one execution on one machine

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| experiment_id | uuid | NN, FK → experiments | |
| machine_id | uuid | NN, FK → lab_machines | |
| run_number | int | NN | |
| status | text | NN, `draft` / `submitted` / `approved` / `rejected` | Default `draft` |
| notes | text | | |
| ingestion_job_id | uuid | FK → ingestion_jobs | Source file, if uploaded |
| created_by | uuid | NN, FK → users | Owner |
| submitted_at | timestamptz | required unless draft | |
| updated_at | timestamptz | NN | |

UK `(experiment_id, run_number)`.

#### `run_parameters`: every value of a run (inputs and results)

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| run_id | uuid | NN, FK → experiment_runs (cascade) | |
| parameter_id | uuid | NN, FK → parameter_definitions | |
| value_numeric | numeric | | In the standard unit |
| value_text | text | | |
| raw_value | text | | As written in the file |
| raw_unit | text | | As written in the file |

UK `(run_id, parameter_id)`. Check: exactly one of `value_numeric` and `value_text` is filled. No `created_at`.

#### `run_reviews`: review history

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| run_id | uuid | NN, FK → experiment_runs (cascade) | |
| reviewer_id | uuid | NN, FK → users | |
| decision | text | NN, `approved` / `rejected` | |
| comment | text | required when rejected | |

### 5.5 Ingestion

#### `ingestion_jobs`: one uploaded file with its mapping and errors

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| lab_id | uuid | NN, FK → labs | |
| experiment_id | uuid | FK → experiments | |
| uploaded_by | uuid | NN, FK → users | |
| file_name | text | NN | |
| file_type | text | NN, `csv` / `xlsx` | |
| storage_uri | text | NN | File stays in object storage |
| checksum_sha256 | text | NN | |
| status | text | NN, `uploaded` / `validating` / `imported` / `failed` | |
| column_mapping | jsonb | | How each column was matched |
| errors | jsonb | | Row-level problems |
| rows_total, rows_imported, rows_failed | int | | |
| completed_at | timestamptz | | |

UK `(lab_id, checksum_sha256)` blocks uploading the same file twice.

Example JSON:

```json
"column_mapping": { "Druck (mTorr)": { "parameter": "chamber_pressure", "unit": "mTorr" } }
"errors":         [ { "row": 3, "column": "ER", "value": "abc", "code": "BAD_TYPE" } ]
```

### 5.6 Audit

#### `audit_logs`: who changed what

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | bigint | PK (identity) | |
| user_id | uuid | FK → users | |
| action | text | NN | `create`, `update`, `submit`, `approve`, `reject`, `login` |
| entity_type | text | NN | `experiment_run`, `run_parameter`, … |
| entity_id | uuid | | |
| old_data, new_data | jsonb | | Before / after |

### 5.7 AI

#### `ai_queries`: questions asked to the AI agent

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| user_id | uuid | NN, FK → users | |
| question | text | NN | |
| generated_sql | text | | |
| answer | text | | |
| source_run_ids | uuid[] | | Runs cited as evidence |
| model_name | text | NN | |
| status | text | NN, `answered` / `no_answer` / `error` | |
| latency_ms | int | | |

#### `benchmark_questions`: fixed test questions

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| question | text | NN | |
| expected_answer | text | NN | |
| answer_type | text | NN, `numeric` / `text` / `list` / `should_refuse` | |
| numeric_tolerance | numeric | | |
| category | text | | `lookup`, `aggregation`, `cross-lab`, `unit-conversion` |
| is_active | boolean | NN, default true | |

No `created_at`.

#### `benchmark_results`: AI score per question, model and prompt

| Column | Type | Constraints | Description |
| --- | --- | --- | --- |
| id | uuid | PK | |
| question_id | uuid | NN, FK → benchmark_questions (cascade) | |
| model_name | text | NN | |
| prompt_version | text | NN | |
| actual_answer | text | | |
| generated_sql | text | | |
| score | numeric | 0–1 | |
| is_correct | boolean | generated: `score = 1` | |
| failure_category | text | `wrong_value` / `wrong_sql` / `unit_error` / `hallucination` / `no_answer` | |
| latency_ms | int | | |
| evaluated_at | timestamptz | NN | Replaces `created_at` |

UK `(question_id, model_name, prompt_version)`.

---

## 6. Views and indexes

| View | Used by | Content |
| --- | --- | --- |
| `v_run_parameter_values` | Web UI, reviewers | One row per value with run, experiment, lab, machine, parameter, unit, raw value and owner |
| `v_ai_approved_values` | AI agent, benchmarks | The same, approved runs only |

| Index | Columns | Supports |
| --- | --- | --- |
| ix_experiments_lab | experiments(lab_id) | Lab pages |
| ix_runs_experiment | experiment_runs(experiment_id) | Experiment detail |
| ix_runs_status | experiment_runs(status) | Review queue |
| ix_rp_param_value | run_parameters(parameter_id, value_numeric) | "pressure > 2 Pa" queries |
| ix_reviews_run | run_reviews(run_id) | Review history |
| ix_audit_entity | audit_logs(entity_type, entity_id) | History of one record |
| ix_ai_queries_user | ai_queries(user_id, created_at) | Question history |

---

## 7. Rules

### 7.1 Role permissions (enforced in the API)

| Action | Admin | Researcher | Reviewer | Viewer |
| --- | :-: | :-: | :-: | :-: |
| Manage users, roles, labs, machines | ✓ | | | |
| Manage parameters and aliases | ✓ | | | |
| Create experiments, upload files | | ✓ | | |
| Edit own runs (draft or rejected) | | ✓ | | |
| Submit own runs | | ✓ | | |
| Approve or reject others' runs | | | ✓ | |
| Read and search data | ✓ | ✓ | ✓ | ✓ |
| Ask the AI | ✓ | ✓ | ✓ | ✓ |
| Run benchmarks | ✓ | | | |

Permissions apply only in the labs listed in `user_roles` (NULL `lab_id` = all labs).

### 7.2 Where each rule is enforced

| Rule | Database | API |
| --- | :-: | :-: |
| Valid references between tables | ✓ (FK) | |
| No duplicate role grants, aliases, machine names, run numbers or file uploads | ✓ (UK) | |
| Status values and parameter categories are valid | ✓ (CHECK) | |
| A submitted run has `submitted_at` | ✓ (CHECK) | |
| One typed value per row | ✓ (CHECK) | |
| A rejection needs a comment | ✓ (CHECK) | |
| A run's machine is in the experiment's lab | | ✓ |
| A value matches the parameter's `data_type`; the parameter is active | | ✓ |
| Nobody reviews their own run | | ✓ |
| Only submitted runs can be reviewed; the review updates the run status | | ✓ (one transaction) |
| Researchers edit only their own draft or rejected runs | | ✓ |
| Every change is written to `audit_logs` | | ✓ |
| AI agent is read-only and sees only approved data | ✓ (DB role on `v_ai_approved_values`) | |

---

## 8. Main flows

### 8.1 Run lifecycle

```mermaid
stateDiagram-v2
    [*] --> draft : created (web or upload)
    draft --> submitted : owner submits
    submitted --> approved : reviewer (not owner) approves
    submitted --> rejected : reviewer rejects with comment
    rejected --> submitted : owner fixes and resubmits
    approved --> [*]
```

### 8.2 CSV/Excel ingestion

1. The file is saved to object storage → `ingestion_jobs` row (the checksum blocks duplicates).
2. Each header is matched via `parameter_aliases`, lab-specific first, then global → saved in `column_mapping`.
3. Values are checked against `data_type`; problems → `errors`.
4. Valid rows → `experiment_runs` (`draft`) + `run_parameters`. Numbers are converted to the standard unit using the unit list in code, and the raw value and unit are kept.

Unit conversion list in code (example):

| Unit | Standard unit | Conversion |
| --- | --- | --- |
| mTorr | Pa | × 0.133322 |
| Torr | Pa | × 133.322 |
| K | degC | − 273.15 |
| kW | W | × 1000 |
| min | s | × 60 |

### 8.3 AI question

1. The user asks → the agent writes SQL against `v_ai_approved_values` with a read-only account.
2. The answer, SQL and cited run ids → `ai_queries`.

### 8.4 Benchmark

1. The runner sends each active `benchmark_questions` row to the AI agent.
2. It compares the answer with `expected_answer` (within `numeric_tolerance`) → one `benchmark_results` row per question, model and prompt version.

---

## 9. Example: one run end to end

Lab A uploads:

```csv
Run,Machine,Druck (mTorr),RF_Pwr,ER
2,ICP-Etcher-01,15,300,182.4
```

Stored in `run_parameters` for run 2:

| parameter | category | value_numeric | unit | raw_value | raw_unit |
| --- | --- | --- | --- | --- | --- |
| chamber_pressure | process_condition | 2.0 | Pa | 15 | mTorr |
| rf_power | process_condition | 300 | W | 300 | W |
| etch_rate | measurement_result | 182.4 | nm/min | 182.4 | nm/min |

After Ben approves the run, the AI can answer "What was the etch rate at 300 W in Lab A?" with 182.4 nm/min and cite run 2.

---

## 10. Simplifications compared with the full design

| Full design (24 tables) | Prototype (16 tables) |
| --- | --- |
| `permissions`, `role_permissions` tables | Fixed permission list in code |
| `units` table with conversion factors | `standard_unit` text + conversion list in code |
| `ingestion_column_mappings`, `ingestion_errors` tables | `column_mapping`, `errors` JSON columns |
| `ai_query_sources` table | `source_run_ids` array |
| `benchmark_suites`, `benchmark_runs` tables | `model_name`, `prompt_version` on results |
| 4 value types (numeric, text, boolean, JSON) and multiple points per run | numeric and text; one value per parameter per run |
| Triggers for type check, self-review and status changes | Checks in the API |
| Two-column keys to enforce same-lab machines and files | Checks in the API |
| Soft delete, optimistic locking, full-text search column, SSO | Not included |

**When moving to production:** move the API-only rules back into the database as constraints and triggers, and add row-level security per lab.
