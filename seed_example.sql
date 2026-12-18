-- AILabCollaborationPlatform: example data (spec §9, one run end to end)
-- Load after schema_prototype.sql:  psql -v ON_ERROR_STOP=1 -f seed_example.sql
-- Fixed UUIDs so tests and docs can refer to rows. Password hashes are
-- placeholders in bcrypt format; they match no real password.

BEGIN;

-- Lab A and its machine
INSERT INTO labs (id, code, lab_name) VALUES
    ('00000000-0000-0000-0000-00000000a001', 'LAB-A', 'Plasma Etching');

INSERT INTO lab_machines (id, lab_id, machine_name, status) VALUES
    ('00000000-0000-0000-0000-00000000b001', '00000000-0000-0000-0000-00000000a001',
     'ICP-Etcher-01', 'available');

-- Users: an Admin (all labs), a Researcher and a Reviewer in Lab A
INSERT INTO users (id, name, email, password_hash) VALUES
    ('00000000-0000-0000-0000-00000000c001', 'Ada Admin',      'admin@example.org',
     '$2b$12$placeholderplaceholderplaceholderplaceholderplace'),
    ('00000000-0000-0000-0000-00000000c002', 'Rita Researcher', 'rita@example.org',
     '$2b$12$placeholderplaceholderplaceholderplaceholderplace'),
    ('00000000-0000-0000-0000-00000000c003', 'Ben',             'ben@example.org',
     '$2b$12$placeholderplaceholderplaceholderplaceholderplace');

INSERT INTO user_roles (user_id, role_id, lab_id) VALUES
    ('00000000-0000-0000-0000-00000000c001', 1, NULL),                                   -- Admin, all labs
    ('00000000-0000-0000-0000-00000000c002', 2, '00000000-0000-0000-0000-00000000a001'), -- Researcher, Lab A
    ('00000000-0000-0000-0000-00000000c003', 3, '00000000-0000-0000-0000-00000000a001'); -- Reviewer, Lab A

-- Standard parameters
INSERT INTO parameter_definitions
    (id, name, display_name, category, data_type, standard_unit, description) VALUES
    ('00000000-0000-0000-0000-00000000d001', 'chamber_pressure', 'Chamber Pressure',
     'process_condition', 'numeric', 'Pa', 'Process chamber pressure during the run.'),
    ('00000000-0000-0000-0000-00000000d002', 'rf_power', 'RF Power',
     'process_condition', 'numeric', 'W', 'RF power applied to the plasma source.'),
    ('00000000-0000-0000-0000-00000000d003', 'etch_rate', 'Etch Rate',
     'measurement_result', 'numeric', 'nm/min', 'Measured material removal rate.');

-- Lab A's column headers
INSERT INTO parameter_aliases (parameter_id, lab_id, source_name, source_unit) VALUES
    ('00000000-0000-0000-0000-00000000d001', '00000000-0000-0000-0000-00000000a001', 'Druck (mTorr)', 'mTorr'),
    ('00000000-0000-0000-0000-00000000d002', '00000000-0000-0000-0000-00000000a001', 'RF_Pwr',        'W'),
    ('00000000-0000-0000-0000-00000000d003', '00000000-0000-0000-0000-00000000a001', 'ER',            'nm/min');

-- Experiment and the uploaded file
INSERT INTO experiments (id, lab_id, name, process_type, created_by) VALUES
    ('00000000-0000-0000-0000-00000000e001', '00000000-0000-0000-0000-00000000a001',
     'SiO2 etch rate vs RF power', 'Plasma Etching', '00000000-0000-0000-0000-00000000c002');

INSERT INTO ingestion_jobs
    (id, lab_id, experiment_id, uploaded_by, file_name, file_type, storage_uri,
     checksum_sha256, status, column_mapping, errors,
     rows_total, rows_imported, rows_failed, completed_at) VALUES
    ('00000000-0000-0000-0000-00000000f001', '00000000-0000-0000-0000-00000000a001',
     '00000000-0000-0000-0000-00000000e001', '00000000-0000-0000-0000-00000000c002',
     'lab_a_run2.csv', 'csv', 's3://ailab-uploads/lab-a/lab_a_run2.csv',
     'b1946ac92492d2347c6235b4d2611184b1946ac92492d2347c6235b4d2611184', 'imported',
     '{"Druck (mTorr)": {"parameter": "chamber_pressure", "unit": "mTorr"},
       "RF_Pwr":        {"parameter": "rf_power",         "unit": "W"},
       "ER":            {"parameter": "etch_rate",        "unit": "nm/min"}}',
     '[]', 1, 1, 0, now());

-- Run 1: still a draft, so it must NOT appear in v_ai_approved_values
INSERT INTO experiment_runs (id, experiment_id, machine_id, run_number, status, created_by) VALUES
    ('00000000-0000-0000-0000-000000001001', '00000000-0000-0000-0000-00000000e001',
     '00000000-0000-0000-0000-00000000b001', 1, 'draft', '00000000-0000-0000-0000-00000000c002');

INSERT INTO run_parameters (run_id, parameter_id, value_numeric, raw_value, raw_unit) VALUES
    ('00000000-0000-0000-0000-000000001001', '00000000-0000-0000-0000-00000000d002', 250,   '250',   'W'),
    ('00000000-0000-0000-0000-000000001001', '00000000-0000-0000-0000-00000000d003', 150.0, '150.0', 'nm/min');

-- Run 2: imported from the file, submitted, then approved by Ben (spec §9)
INSERT INTO experiment_runs
    (id, experiment_id, machine_id, run_number, status, ingestion_job_id, created_by, submitted_at) VALUES
    ('00000000-0000-0000-0000-000000001002', '00000000-0000-0000-0000-00000000e001',
     '00000000-0000-0000-0000-00000000b001', 2, 'submitted',
     '00000000-0000-0000-0000-00000000f001', '00000000-0000-0000-0000-00000000c002', now());

-- 15 mTorr × 0.133322 = 2.0 Pa (rounded)
INSERT INTO run_parameters (run_id, parameter_id, value_numeric, raw_value, raw_unit) VALUES
    ('00000000-0000-0000-0000-000000001002', '00000000-0000-0000-0000-00000000d001', 2.0,   '15',    'mTorr'),
    ('00000000-0000-0000-0000-000000001002', '00000000-0000-0000-0000-00000000d002', 300,   '300',   'W'),
    ('00000000-0000-0000-0000-000000001002', '00000000-0000-0000-0000-00000000d003', 182.4, '182.4', 'nm/min');

-- Review and status change together, as the API will do in one transaction
INSERT INTO run_reviews (run_id, reviewer_id, decision, comment) VALUES
    ('00000000-0000-0000-0000-000000001002', '00000000-0000-0000-0000-00000000c003',
     'approved', 'Values consistent with previous runs.');

UPDATE experiment_runs
SET status = 'approved', updated_at = now()
WHERE id = '00000000-0000-0000-0000-000000001002';

-- Benchmark question from §9
INSERT INTO benchmark_questions
    (question, expected_answer, answer_type, numeric_tolerance, category) VALUES
    ('What was the etch rate at 300 W in Lab A?', '182.4', 'numeric', 0.1, 'lookup');

COMMIT;
