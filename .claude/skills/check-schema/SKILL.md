---
name: check-schema
description: Verify schema_prototype.sql in a throwaway postgres:16 container. Use after creating or editing the schema, or when asked whether the schema works.
---

Prove `schema_prototype.sql` loads cleanly and its database-level rules (spec §7.2, "Database" column) actually reject bad data. `psql` is not on the host; everything runs through `docker exec`.

## Steps

1. **Start** a disposable container:
   `docker run -d --rm --name ailab-schema-check -e POSTGRES_PASSWORD=check postgres:16`
   Poll `docker exec ailab-schema-check pg_isready -U postgres` until it reports accepting connections. If the name is taken, a previous run leaked: `docker rm -f ailab-schema-check` and retry.

2. **Load** the schema, stopping on the first error:
   `docker exec -i ailab-schema-check psql -U postgres -v ON_ERROR_STOP=1 < schema_prototype.sql`
   Then load `seed_example.sql` the same way; the probes in step 4 run against that data.
   Done when both exit 0. On failure, report the failing statement and stop (go to step 5).

3. **Inventory**: confirm 16 tables and views `v_run_parameter_values` and `v_ai_approved_values` exist (`\dt`, `\dv`). List any missing or extra relations against spec §5–6.

4. **Probe constraints.** Insert minimal seed rows, then run each probe inside `BEGIN; ... ROLLBACK;` so probes stay independent. Each probe must **fail** with the expected error; a probe that succeeds is a missing constraint:
   - `run_parameters` row with both `value_numeric` and `value_text` set, and one with neither.
   - `run_reviews` with `decision = 'rejected'` and NULL `comment`.
   - `experiment_runs` with `status = 'submitted'` and NULL `submitted_at`.
   - Duplicate `user_roles` grant with NULL `lab_id` (tests `NULLS NOT DISTINCT`); same for `parameter_aliases`.
   - Duplicate `(lab_id, checksum_sha256)` in `ingestion_jobs`; duplicate `(experiment_id, run_number)`.
   - Invalid status / category / `data_type` values on each CHECKed column.
   - As the AI read-only role (if the schema defines one): `SELECT` from a base table must be denied; `SELECT` from `v_ai_approved_values` must succeed and return only approved runs.

   Done when every probe has a recorded pass/fail.

5. **Clean up**: `docker rm -fv ailab-schema-check`, even after a failure. The `-v` also removes the container's data volume. Never touch `ailab-db` or the `ailab-pgdata` volume; they hold the main database.

## Report

A table of probe → expected → actual, followed by load errors and missing relations. Name each gap as a fix to `schema_prototype.sql`; flag any that would mean diverging from the spec.
