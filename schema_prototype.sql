-- AILabCollaborationPlatform: prototype schema
-- Spec: .claude/spec/01-database-design.md (PostgreSQL 15+, tested on 16)
-- 16 tables, 2 views, no triggers.
-- Load into an empty database:  psql -v ON_ERROR_STOP=1 -f schema_prototype.sql
--
-- The database enforces structure (FK / UK / CHECK). Rules that depend on the
-- logged-in user (spec §7.2, "API" column) are enforced by the API.

BEGIN;

CREATE EXTENSION IF NOT EXISTS citext;

-- ---------------------------------------------------------------------------
-- 5.1 Organisation
-- ---------------------------------------------------------------------------

CREATE TABLE labs (
    id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    code        text        NOT NULL CONSTRAINT uq_labs_code UNIQUE,
    lab_name    text        NOT NULL CONSTRAINT uq_labs_lab_name UNIQUE,
    created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE lab_machines (
    id            uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    lab_id        uuid        NOT NULL REFERENCES labs (id),
    machine_name  text        NOT NULL,
    status        text        NOT NULL DEFAULT 'available'
                  CONSTRAINT ck_lab_machines_status
                  CHECK (status IN ('available', 'maintenance', 'retired')),
    created_at    timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_lab_machines_lab_name UNIQUE (lab_id, machine_name)
);

-- ---------------------------------------------------------------------------
-- 5.2 Users and roles
-- ---------------------------------------------------------------------------

CREATE TABLE users (
    id             uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    name           text        NOT NULL,
    email          citext      NOT NULL CONSTRAINT uq_users_email UNIQUE,
    password_hash  text        NOT NULL,
    is_active      boolean     NOT NULL DEFAULT true,
    created_at     timestamptz NOT NULL DEFAULT now()
);

-- Permissions per role are defined in code (spec §7.1).
CREATE TABLE roles (
    id    smallint PRIMARY KEY,
    name  text     NOT NULL CONSTRAINT uq_roles_name UNIQUE
);

INSERT INTO roles (id, name) VALUES
    (1, 'Admin'),
    (2, 'Researcher'),
    (3, 'Reviewer'),
    (4, 'Viewer');

-- lab_id NULL = the grant applies to all labs.
CREATE TABLE user_roles (
    id       uuid     PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id  uuid     NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    role_id  smallint NOT NULL REFERENCES roles (id),
    lab_id   uuid     REFERENCES labs (id),
    CONSTRAINT uq_user_roles_grant UNIQUE NULLS NOT DISTINCT (user_id, role_id, lab_id)
);

-- ---------------------------------------------------------------------------
-- 5.3 Dynamic parameters (EAV: a new parameter is a new row, never a column)
-- ---------------------------------------------------------------------------

CREATE TABLE parameter_definitions (
    id             uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    name           text        NOT NULL CONSTRAINT uq_parameter_definitions_name UNIQUE,
    display_name   text        NOT NULL,
    category       text        NOT NULL
                   CONSTRAINT ck_parameter_definitions_category
                   CHECK (category IN ('process_condition', 'measurement_result')),
    data_type      text        NOT NULL
                   CONSTRAINT ck_parameter_definitions_data_type
                   CHECK (data_type IN ('numeric', 'text')),
    standard_unit  text,
    description    text,
    is_active      boolean     NOT NULL DEFAULT true,
    created_at     timestamptz NOT NULL DEFAULT now(),
    -- A unit only makes sense on numeric parameters (numeric may be dimensionless).
    CONSTRAINT ck_parameter_definitions_unit_numeric_only
        CHECK (data_type = 'numeric' OR standard_unit IS NULL)
);

-- lab_id NULL = global alias. Ingestion matches lab-specific first, then global.
CREATE TABLE parameter_aliases (
    id            uuid   PRIMARY KEY DEFAULT gen_random_uuid(),
    parameter_id  uuid   NOT NULL REFERENCES parameter_definitions (id) ON DELETE CASCADE,
    lab_id        uuid   REFERENCES labs (id),
    source_name   citext NOT NULL,
    source_unit   text,
    CONSTRAINT uq_parameter_aliases_lab_source UNIQUE NULLS NOT DISTINCT (lab_id, source_name)
);

-- ---------------------------------------------------------------------------
-- 5.4 / 5.5 Experiments, ingestion and results
-- (ingestion_jobs comes before experiment_runs, which references it)
-- ---------------------------------------------------------------------------

CREATE TABLE experiments (
    id            uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    lab_id        uuid        NOT NULL REFERENCES labs (id),
    name          text        NOT NULL,
    process_type  text,
    description   text,
    created_by    uuid        NOT NULL REFERENCES users (id),
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now()   -- set by the API on update
);

CREATE TABLE ingestion_jobs (
    id               uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    lab_id           uuid        NOT NULL REFERENCES labs (id),
    experiment_id    uuid        REFERENCES experiments (id),
    uploaded_by      uuid        NOT NULL REFERENCES users (id),
    file_name        text        NOT NULL,
    file_type        text        NOT NULL
                     CONSTRAINT ck_ingestion_jobs_file_type
                     CHECK (file_type IN ('csv', 'xlsx')),
    storage_uri      text        NOT NULL,
    checksum_sha256  text        NOT NULL
                     CONSTRAINT ck_ingestion_jobs_checksum_format
                     CHECK (checksum_sha256 ~ '^[0-9a-f]{64}$'),
    status           text        NOT NULL DEFAULT 'uploaded'
                     CONSTRAINT ck_ingestion_jobs_status
                     CHECK (status IN ('uploaded', 'validating', 'imported', 'failed')),
    column_mapping   jsonb,
    errors           jsonb,
    rows_total       int CONSTRAINT ck_ingestion_jobs_rows_total    CHECK (rows_total >= 0),
    rows_imported    int CONSTRAINT ck_ingestion_jobs_rows_imported CHECK (rows_imported >= 0),
    rows_failed      int CONSTRAINT ck_ingestion_jobs_rows_failed   CHECK (rows_failed >= 0),
    completed_at     timestamptz,
    created_at       timestamptz NOT NULL DEFAULT now(),
    -- Blocks uploading the same file twice to one lab.
    CONSTRAINT uq_ingestion_jobs_lab_checksum UNIQUE (lab_id, checksum_sha256)
);

CREATE TABLE experiment_runs (
    id                uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    experiment_id     uuid        NOT NULL REFERENCES experiments (id),
    machine_id        uuid        NOT NULL REFERENCES lab_machines (id),
    run_number        int         NOT NULL
                      CONSTRAINT ck_experiment_runs_run_number CHECK (run_number > 0),
    status            text        NOT NULL DEFAULT 'draft'
                      CONSTRAINT ck_experiment_runs_status
                      CHECK (status IN ('draft', 'submitted', 'approved', 'rejected')),
    notes             text,
    ingestion_job_id  uuid        REFERENCES ingestion_jobs (id),
    created_by        uuid        NOT NULL REFERENCES users (id),
    submitted_at      timestamptz,
    created_at        timestamptz NOT NULL DEFAULT now(),
    updated_at        timestamptz NOT NULL DEFAULT now(),   -- set by the API on update
    CONSTRAINT uq_experiment_runs_number UNIQUE (experiment_id, run_number),
    CONSTRAINT ck_experiment_runs_submitted_at
        CHECK (status = 'draft' OR submitted_at IS NOT NULL)
);

-- One value per parameter per run. Numbers are in the parameter's standard_unit;
-- raw_value / raw_unit keep what the source file said.
CREATE TABLE run_parameters (
    id             uuid    PRIMARY KEY DEFAULT gen_random_uuid(),
    run_id         uuid    NOT NULL REFERENCES experiment_runs (id) ON DELETE CASCADE,
    parameter_id   uuid    NOT NULL REFERENCES parameter_definitions (id),
    value_numeric  numeric,
    value_text     text,
    raw_value      text,
    raw_unit       text,
    CONSTRAINT uq_run_parameters_run_param UNIQUE (run_id, parameter_id),
    CONSTRAINT ck_run_parameters_one_value
        CHECK (num_nonnulls(value_numeric, value_text) = 1)
);

CREATE TABLE run_reviews (
    id           uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    run_id       uuid        NOT NULL REFERENCES experiment_runs (id) ON DELETE CASCADE,
    reviewer_id  uuid        NOT NULL REFERENCES users (id),
    decision     text        NOT NULL
                 CONSTRAINT ck_run_reviews_decision
                 CHECK (decision IN ('approved', 'rejected')),
    comment      text,
    created_at   timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT ck_run_reviews_rejection_comment
        CHECK (decision <> 'rejected' OR (comment IS NOT NULL AND btrim(comment) <> ''))
);

-- ---------------------------------------------------------------------------
-- 5.6 Audit (written by the API for every change)
-- ---------------------------------------------------------------------------

CREATE TABLE audit_logs (
    id           bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id      uuid        REFERENCES users (id),
    action       text        NOT NULL,
    entity_type  text        NOT NULL,
    entity_id    uuid,
    old_data     jsonb,
    new_data     jsonb,
    created_at   timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 5.7 AI
-- ---------------------------------------------------------------------------

CREATE TABLE ai_queries (
    id              uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         uuid        NOT NULL REFERENCES users (id),
    question        text        NOT NULL,
    generated_sql   text,
    answer          text,
    source_run_ids  uuid[],
    model_name      text        NOT NULL,
    status          text        NOT NULL
                    CONSTRAINT ck_ai_queries_status
                    CHECK (status IN ('answered', 'no_answer', 'error')),
    latency_ms      int         CONSTRAINT ck_ai_queries_latency CHECK (latency_ms >= 0),
    created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE benchmark_questions (
    id                 uuid    PRIMARY KEY DEFAULT gen_random_uuid(),
    question           text    NOT NULL,
    expected_answer    text    NOT NULL,
    answer_type        text    NOT NULL
                       CONSTRAINT ck_benchmark_questions_answer_type
                       CHECK (answer_type IN ('numeric', 'text', 'list', 'should_refuse')),
    numeric_tolerance  numeric CONSTRAINT ck_benchmark_questions_tolerance
                       CHECK (numeric_tolerance >= 0),
    category           text,
    is_active          boolean NOT NULL DEFAULT true
);

CREATE TABLE benchmark_results (
    id                uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    question_id       uuid        NOT NULL REFERENCES benchmark_questions (id) ON DELETE CASCADE,
    model_name        text        NOT NULL,
    prompt_version    text        NOT NULL,
    actual_answer     text,
    generated_sql     text,
    score             numeric     CONSTRAINT ck_benchmark_results_score
                      CHECK (score BETWEEN 0 AND 1),
    is_correct        boolean     GENERATED ALWAYS AS (score = 1) STORED,
    failure_category  text        CONSTRAINT ck_benchmark_results_failure_category
                      CHECK (failure_category IN
                             ('wrong_value', 'wrong_sql', 'unit_error', 'hallucination', 'no_answer')),
    latency_ms        int         CONSTRAINT ck_benchmark_results_latency CHECK (latency_ms >= 0),
    evaluated_at      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_benchmark_results_question_model_prompt
        UNIQUE (question_id, model_name, prompt_version)
);

-- ---------------------------------------------------------------------------
-- 6. Indexes
-- ---------------------------------------------------------------------------

CREATE INDEX ix_experiments_lab   ON experiments (lab_id);
CREATE INDEX ix_runs_experiment   ON experiment_runs (experiment_id);
CREATE INDEX ix_runs_status       ON experiment_runs (status);
CREATE INDEX ix_rp_param_value    ON run_parameters (parameter_id, value_numeric);
CREATE INDEX ix_reviews_run       ON run_reviews (run_id);
CREATE INDEX ix_audit_entity      ON audit_logs (entity_type, entity_id);
CREATE INDEX ix_ai_queries_user   ON ai_queries (user_id, created_at);

-- ---------------------------------------------------------------------------
-- 6. Views
-- Owner rights (no security_invoker): readers of a view need no base-table access.
-- The owner is exposed by name only, never email or password_hash.
-- ---------------------------------------------------------------------------

CREATE VIEW v_run_parameter_values AS
SELECT
    r.id               AS run_id,
    r.run_number,
    r.status           AS run_status,
    r.submitted_at,
    e.id               AS experiment_id,
    e.name             AS experiment_name,
    e.process_type,
    l.id               AS lab_id,
    l.code             AS lab_code,
    l.lab_name,
    m.machine_name,
    p.id               AS parameter_id,
    p.name             AS parameter_name,
    p.display_name,
    p.category,
    p.data_type,
    p.description      AS parameter_description,
    rp.value_numeric,
    rp.value_text,
    p.standard_unit,
    rp.raw_value,
    rp.raw_unit,
    u.name             AS owner_name
FROM run_parameters rp
JOIN experiment_runs       r ON r.id = rp.run_id
JOIN experiments           e ON e.id = r.experiment_id
JOIN labs                  l ON l.id = e.lab_id
JOIN lab_machines          m ON m.id = r.machine_id
JOIN parameter_definitions p ON p.id = rp.parameter_id
JOIN users                 u ON u.id = r.created_by;

CREATE VIEW v_ai_approved_values AS
SELECT *
FROM v_run_parameter_values
WHERE run_status = 'approved';

COMMENT ON VIEW v_ai_approved_values IS
    'Every parameter value of approved experiment runs, one row per value. The only relation the AI agent can read.';
COMMENT ON COLUMN v_ai_approved_values.run_id IS 'Cite this id as evidence for an answer.';
COMMENT ON COLUMN v_ai_approved_values.run_number IS 'Run number within its experiment.';
COMMENT ON COLUMN v_ai_approved_values.lab_code IS 'Short lab code, e.g. LAB-A.';
COMMENT ON COLUMN v_ai_approved_values.parameter_name IS 'Standard parameter name, e.g. chamber_pressure, rf_power, etch_rate.';
COMMENT ON COLUMN v_ai_approved_values.category IS 'process_condition (an input) or measurement_result (an outcome).';
COMMENT ON COLUMN v_ai_approved_values.value_numeric IS 'Numeric value, already converted to standard_unit. NULL for text parameters.';
COMMENT ON COLUMN v_ai_approved_values.value_text IS 'Text value. NULL for numeric parameters.';
COMMENT ON COLUMN v_ai_approved_values.standard_unit IS 'Unit of value_numeric.';
COMMENT ON COLUMN v_ai_approved_values.raw_value IS 'Value exactly as written in the source file, before unit conversion.';
COMMENT ON COLUMN v_ai_approved_values.raw_unit IS 'Unit as written in the source file.';
COMMENT ON COLUMN v_ai_approved_values.parameter_description IS 'Data-dictionary text for the parameter.';

-- ---------------------------------------------------------------------------
-- AI read-only role: SELECT on v_ai_approved_values and nothing else.
-- Roles are cluster-wide, so create it only if it does not exist yet.
-- ---------------------------------------------------------------------------

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'ai_readonly') THEN
        CREATE ROLE ai_readonly NOLOGIN;
    END IF;
END
$$;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM ai_readonly;
GRANT USAGE ON SCHEMA public TO ai_readonly;
GRANT SELECT ON v_ai_approved_values TO ai_readonly;

COMMIT;

-- The login account is created by deployment config, not here, e.g.:
--   CREATE ROLE ai_agent LOGIN PASSWORD '<from secret store>' IN ROLE ai_readonly;
