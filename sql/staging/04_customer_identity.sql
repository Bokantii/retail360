-- Retail360: one canonical customer per real person, across web and store systems.
--
-- Matching rules, in order (deterministic, explainable, never on names):
--   1. LOYALTY_ID         same loyalty ID -> same person
--   2. EMAIL_TO_LOYALTY   no loyalty ID, but the email belongs to exactly one loyalty member
--   3. EMAIL_EXACT        no loyalty IDs involved, email used by at most one record per system
--   4. UNMATCHED          anything else stays on its own (safer than a wrong merge)
-- email_conflict_flag: the same email is attached to 2+ different loyalty IDs -> never merged,
-- flagged for a human to review.

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS staging.customer_identity_map CASCADE;

CREATE TABLE staging.customer_identity_map AS
WITH src AS (
    SELECT 'WEB' AS source_system, customer_id AS source_customer_id, loyalty_id, email_norm,
           city, province, segment, source_updated_at
    FROM staging.stg_web_customers
    UNION ALL
    SELECT 'POS', customer_id, loyalty_id, email_norm, city, province, segment, source_updated_at
    FROM staging.stg_pos_customers
),
email_loyalty AS (            -- how many different loyalty IDs use each email
    SELECT email_norm, count(DISTINCT loyalty_id) AS n_loyalty, min(loyalty_id) AS the_loyalty_id
    FROM src WHERE loyalty_id IS NOT NULL
    GROUP BY email_norm
),
email_use AS (                -- how many records per system use each email
    SELECT email_norm,
           count(*) FILTER (WHERE source_system = 'WEB') AS n_web,
           count(*) FILTER (WHERE source_system = 'POS') AS n_pos
    FROM src GROUP BY email_norm
),
keyed AS (
    SELECT s.*,
           CASE
               WHEN s.loyalty_id IS NOT NULL                            THEN 'LOY:' || s.loyalty_id
               WHEN el.n_loyalty = 1                                    THEN 'LOY:' || el.the_loyalty_id
               WHEN el.n_loyalty IS NULL AND eu.n_web <= 1 AND eu.n_pos <= 1 THEN 'EML:' || s.email_norm
               ELSE 'SRC:' || s.source_system || ':' || s.source_customer_id
           END AS canonical_key,
           CASE
               WHEN s.loyalty_id IS NOT NULL                            THEN 'LOYALTY_ID'
               WHEN el.n_loyalty = 1                                    THEN 'EMAIL_TO_LOYALTY'
               WHEN el.n_loyalty IS NULL AND eu.n_web <= 1 AND eu.n_pos <= 1 THEN 'EMAIL_EXACT'
               ELSE 'UNMATCHED'
           END AS match_rule,
           coalesce(el.n_loyalty, 0) > 1 AS email_conflict_flag
    FROM src s
    LEFT JOIN email_loyalty el ON el.email_norm = s.email_norm
    LEFT JOIN email_use     eu ON eu.email_norm = s.email_norm
)
SELECT 'C' || lpad(dense_rank() OVER (ORDER BY canonical_key)::text, 6, '0') AS canonical_customer_id,
       k.source_system, k.source_customer_id, k.loyalty_id, k.email_norm, k.city, k.province, k.segment,
       k.source_updated_at, k.canonical_key,
       -- a record that matched nobody is labelled NO_MATCH, whatever rule produced its key
       CASE WHEN count(*) OVER (PARTITION BY k.canonical_key) = 1 AND k.match_rule <> 'LOYALTY_ID'
            THEN 'NO_MATCH' ELSE k.match_rule END       AS match_rule,
       count(*) OVER (PARTITION BY k.canonical_key)    AS records_in_group,
       k.email_conflict_flag
FROM keyed k;

ALTER TABLE staging.customer_identity_map ADD PRIMARY KEY (source_system, source_customer_id);
