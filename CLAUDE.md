# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Status

Pre-code. The only design input is `.claude/spec/01-database-design.md` (PostgreSQL prototype, 16 tables, 2 views). The schema lives in `schema_prototype.sql` at the repo root, with example data in `seed_example.sql`. Implementation plans are in `.claude/plans/`.

The spec is a **starting draft**: code may diverge from it when there is a reason. Call out each divergence in your reply so the spec can be updated later.

No backend/API language or framework has been chosen. Ask before picking one or adding a manifest (`package.json`, `pyproject.toml`, …).

## Design rules that are easy to break

- **Parameters are rows (EAV).** A new experimental parameter is a row in `parameter_definitions` (plus `parameter_aliases` for lab-specific headers), never a new column.
- **Numeric values are stored in the parameter's `standard_unit`** in `run_parameters.value_numeric`; the original `raw_value` / `raw_unit` are always kept. Unit conversion lives in code, not a table.
- **DB enforces structure, API enforces behaviour** (spec §7.2). FKs, UKs and CHECKs go in SQL; user-dependent rules (no self-review, own-draft-only edits, same-lab machine, type matches `data_type`, audit logging) go in the API. The prototype has **no triggers**.
- **The AI agent reads only `v_ai_approved_values`**, through a dedicated read-only DB role. Never grant it base tables.
- **NULL `lab_id` means "all labs"** in `user_roles` and `parameter_aliases`; their unique keys use `NULLS NOT DISTINCT` (why Postgres 15+ is required).
- Needs the `citext` extension (`users.email`, `parameter_aliases.source_name`).

## Local database

Postgres runs in Docker (`postgres:16`). `psql` is not installed on the host; run it inside the container (`docker exec -i <container> psql -U postgres ...`). Use `/check-schema` to verify `schema_prototype.sql` loads and its constraints hold.
