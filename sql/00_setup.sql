-- Retail360: create the layers (safe to rerun).
--   raw        files exactly as received, every column text
--   staging    validated, typed, cleaned; one outcome for every raw row
--   analytics  star schema for reporting
--   audit      test results
\set ON_ERROR_STOP on
CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS analytics;
CREATE SCHEMA IF NOT EXISTS audit;
