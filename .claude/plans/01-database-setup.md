# Plan: 01 — Database setup

## Context

The spec `.claude/spec/01-database-design.md` describes a PostgreSQL 15+ prototype with 16 tables, 2 views, 7 indexes and no triggers. It is meant to show four things: parameters can be added without schema changes (stored as rows, the EAV pattern), lab-scoped roles with draft → review → approve, structured CSV/Excel ingestion, and an AI agent that reads only approved data. No SQL exists yet. This step produces the schema plus an example dataset, and proves both load in a disposable `postgres:16` container and that the database rejects bad data. The spec is a starting draft, so every divergence from it is listed in the summary below.

**First action once approved:** copy this plan to `.claude/plans/01-database-setup.md`, the location the user asked for.

## Files

| File | Action |
| --- | --- |
| `.claude/plans/01-database-setup.md` | Create (copy of this plan) |
| `schema_prototype.sql` (repo root) | Create: full schema |
| `seed_example.sql` (repo root) | Create: §9 example data |
| `CLAUDE.md` | Fix stale spec path `spec/DatabaseDesign_Prototype.md` → `.claude/spec/01-database-design.md` |
| `.claude/skills/check-schema/SKILL.md` | Reuse for verification; add a step that loads `seed_example.sql` after the schema |

No `docker-compose.yml` (out of scope by user choice).

## `schema_prototype.sql`: structure

Runs in one transaction (`BEGIN … COMMIT`) under `psql -v ON_ERROR_STOP=1`, against an empty database.

1. **Extensions:** `CREATE EXTENSION IF NOT EXISTS citext;`. UUIDs use the built-in `gen_random_uuid()`, so `pgcrypto` isn't needed.
2. **Shared conventions:**
   - `id uuid PRIMARY KEY DEFAULT gen_random_uuid()`.
   - `created_at timestamptz NOT NULL DEFAULT now()` on every table except those the spec excludes: `roles`, `user_roles`, `parameter_aliases`, `run_parameters`, `benchmark_questions`. `benchmark_results` uses `evaluated_at` instead.
   - `updated_at timestamptz NOT NULL DEFAULT now()` on `experiments` and `experiment_runs`. The API sets it on update because there are no triggers.
   - Status-style values use `text` plus a `CHECK (col IN (...))` rather than enum types, so values can be added with one `ALTER … CHECK` change.
3. **Tables, in foreign-key dependency order:**
   `labs` → `lab_machines` → `users` → `roles` (+ seed rows 1 Admin, 2 Researcher, 3 Reviewer, 4 Viewer) → `user_roles` → `parameter_definitions` → `parameter_aliases` → `experiments` → `ingestion_jobs` → `experiment_runs` → `run_parameters` → `run_reviews` → `audit_logs` (`bigint GENERATED ALWAYS AS IDENTITY`) → `ai_queries` → `benchmark_questions` → `benchmark_results`.
   Columns, NOT NULLs, defaults and cascade rules follow spec §5 exactly. Cascades apply only where the spec says so: `user_roles.user_id`, `parameter_aliases.parameter_id`, `run_parameters.run_id`, `run_reviews.run_id`, `benchmark_results.question_id`. Every other foreign key uses the default (`NO ACTION`).
4. **Database rules from spec §7.2, as named constraints so test failures show readable names:**
   - Unique keys: `lab_machines(lab_id, machine_name)`, `experiment_runs(experiment_id, run_number)`, `run_parameters(run_id, parameter_id)`, `ingestion_jobs(lab_id, checksum_sha256)`, `benchmark_results(question_id, model_name, prompt_version)`, plus the single-column keys on `labs.code`, `labs.lab_name`, `users.email`, `roles.name` and `parameter_definitions.name`.
   - `UNIQUE NULLS NOT DISTINCT` on `user_roles(user_id, role_id, lab_id)` and `parameter_aliases(lab_id, source_name)`. This is the PG15+ feature that lets a blank `lab_id` mean "all labs" without allowing duplicates.
   - `run_parameters`: `CHECK (num_nonnulls(value_numeric, value_text) = 1)`.
   - `experiment_runs`: `CHECK (status = 'draft' OR submitted_at IS NOT NULL)`.
   - `run_reviews`: `CHECK (decision <> 'rejected' OR (comment IS NOT NULL AND btrim(comment) <> ''))`.
   - `parameter_definitions`: `CHECK (data_type = 'numeric' OR standard_unit IS NULL)`. This allows dimensionless numeric parameters.
   - `benchmark_results`: `score CHECK (score BETWEEN 0 AND 1)`, `is_correct boolean GENERATED ALWAYS AS (score = 1) STORED`, and `failure_category` nullable with a CHECK on the 5 values.
   - Enumerated values from spec §5 (each with a CHECK): `lab_machines.status`, `parameter_definitions.category` and `data_type`, `experiment_runs.status` (default `'draft'`), `run_reviews.decision`, `ingestion_jobs.file_type` and `status`, `ai_queries.status`, `benchmark_questions.answer_type`.
5. **Indexes:** the 7 from spec §6, with the names given there.
6. **Views:**
   - `v_run_parameter_values`: joins `run_parameters`, `experiment_runs`, `experiments`, `labs`, `lab_machines`, `parameter_definitions` and the owner in `users`. Columns: run id/number/status, experiment id/name/process_type, lab code/name, machine_name, parameter name/display_name/category/data_type, `value_numeric`, `value_text`, `standard_unit`, `raw_value`, `raw_unit`, owner name, and `submitted_at`. Never `email` or `password_hash`.
   - `v_ai_approved_values`: `SELECT … FROM v_run_parameter_values WHERE run_status = 'approved'`.
   - `COMMENT ON VIEW` / `COMMENT ON COLUMN` for the AI view, so the agent can use them as a data dictionary.
7. **AI read-only role:**
   - Created in a `DO` block so it runs only when the role doesn't exist yet: `ai_readonly NOLOGIN`.
   - `REVOKE ALL ON ALL TABLES IN SCHEMA public FROM ai_readonly`, then `GRANT USAGE ON SCHEMA public` and `GRANT SELECT ON v_ai_approved_values` only.
   - The views keep the default owner-rights behaviour (no `security_invoker`), so the role can read the view without having access to the base tables.
   - The login account and its password are created outside this file (deployment config), as `CREATE ROLE ai_agent LOGIN … IN ROLE ai_readonly`. A commented example goes at the end of the file.

### Additions beyond the spec, to note in the final summary

- `checksum_sha256 CHECK (checksum_sha256 ~ '^[0-9a-f]{64}$')`.
- `rows_total`, `rows_imported` and `rows_failed` must be `>= 0`; `latency_ms` must be `>= 0`; `run_number` must be `> 0`; `numeric_tolerance` must be `>= 0`.
- A blank rejection comment (only whitespace) counts as missing.
- The views expose the owner's name only, never contact or login details.

## `seed_example.sql`: the spec §9 example

Uses fixed UUIDs so tests and documentation can refer to the rows. It is loaded after the schema.

- **Labs:** `LAB-A` / Plasma Etching, with machine `ICP-Etcher-01` (`available`).
- **Users:** a researcher (owner) and "Ben" as Reviewer, both scoped to `LAB-A`, plus one Admin with a blank `lab_id`. `password_hash` gets a placeholder bcrypt-format string.
- **Parameters:** `chamber_pressure` (numeric, Pa), `rf_power` (numeric, W) and `etch_rate` (numeric, nm/min, `measurement_result`), each with a description.
- **Aliases for LAB-A:** `Druck (mTorr)` → chamber_pressure (mTorr), `RF_Pwr` → rf_power, `ER` → etch_rate.
- **Experiment:** "SiO2 etch rate vs RF power" with one `ingestion_jobs` row (`imported`, with a `column_mapping` JSON like spec §5.5).
- **Run 2:** inserted as `submitted` with `submitted_at`. A `run_reviews` row (`approved`, by Ben) is then added and the run is updated to `approved`, mirroring the one-transaction flow the API will use.
- **Values:** pressure 2.0 Pa (raw `15` / `mTorr`), rf_power 300 W, etch_rate 182.4 nm/min.
- **A second run in `draft`,** so the AI view can be shown to exclude it.
- **One `benchmark_questions` row:** "What was the etch rate at 300 W in Lab A?" → `182.4`, `numeric`, tolerance 0.1, category `lookup`.

## Verification

Run the `/check-schema` skill (`.claude/skills/check-schema/SKILL.md`) in a throwaway `postgres:16` container, which avoids needing `psql` on the host:

1. The schema loads with `ON_ERROR_STOP=1`, then `seed_example.sql` loads. Both must exit 0.
2. The inventory shows 16 tables and 2 views.
3. Inserts that break each database rule must fail with the expected constraint name:
   - a value row with both values, and one with neither;
   - a rejection with a NULL or blank comment;
   - a submitted run without `submitted_at`;
   - duplicate global `user_roles` and `parameter_aliases` rows (blank `lab_id`);
   - a duplicate checksum and a duplicate run number;
   - invalid status, category or `data_type` values;
   - a `standard_unit` on a text parameter;
   - a score above 1.
4. The AI role, run as `SET ROLE ai_readonly`:
   - `SELECT` from `experiment_runs` and `users` is denied;
   - `SELECT` from `v_ai_approved_values` succeeds;
   - the draft run is absent from `v_ai_approved_values`;
   - `INSERT` on any table is denied.
5. **The §9 answer:** as `ai_readonly`, `SELECT value_numeric FROM v_ai_approved_values WHERE lab_code='LAB-A' AND parameter_name='etch_rate' AND run_id IN (SELECT run_id FROM v_ai_approved_values WHERE parameter_name='rf_power' AND value_numeric=300)` must return `182.4`, from run 2.
6. **Re-run safety:** loading the schema a second time on a fresh database works; creating `ai_readonly` doesn't fail if the role already exists in the cluster.
7. Clean up: `docker rm -f ailab-schema-check`.

Finish with a table of probe → expected → actual results, then list the divergences from the spec (the additions above).
