-- Retail360: the timezone policy, written once and reused everywhere.
--
-- staging.resolve_local_time(local wall-clock time, IANA zone, optional UTC offset)
-- returns the real instant (timestamptz) or a reason code explaining why it can't be trusted.
--
-- Rules (see docs/decisions.md):
--   1. Offset supplied  -> use it, but only if it agrees with the zone at that wall time.
--   2. No offset        -> interpret the wall time in the zone, unless that time
--        a) doesn't exist (spring-forward gap, e.g. 02:30 on 2025-03-09 in Toronto), or
--        b) happens twice (fall-back overlap, e.g. 01:30 on 2025-11-02) -> can't pick one.
--
-- How the checks work:
--   local AT TIME ZONE zone   -> turns a wall time into an instant (Postgres guesses in gaps/overlaps)
--   instant AT TIME ZONE zone -> turns an instant back into the wall time in that zone
--   Gap:     the round trip doesn't give back the same wall time.
--   Overlap: the same wall time also appears one hour earlier or later.

\set ON_ERROR_STOP on

CREATE OR REPLACE FUNCTION staging.resolve_local_time(local_ts timestamp, zone text, utc_offset text)
RETURNS TABLE (instant timestamptz, reason_code text)
LANGUAGE sql STABLE AS $$
    WITH c AS (
        SELECT local_ts,
               zone,
               nullif(trim(utc_offset), '')            AS off,
               local_ts AT TIME ZONE zone              AS guess
    ),
    checks AS (
        SELECT *,
               CASE WHEN off ~ '^[+-]\d{2}:\d{2}$'
                    THEN (local_ts::text || off)::timestamptz END                       AS offset_instant,
               (guess AT TIME ZONE zone) <> local_ts                                    AS is_gap,
               ((guess - interval '1 hour') AT TIME ZONE zone) = local_ts
                 OR ((guess + interval '1 hour') AT TIME ZONE zone) = local_ts          AS is_overlap
        FROM c
    )
    SELECT
        CASE
            WHEN local_ts IS NULL OR zone IS NULL                       THEN NULL
            WHEN off IS NOT NULL AND offset_instant IS NULL             THEN NULL
            WHEN off IS NOT NULL
                 AND (offset_instant AT TIME ZONE zone) = local_ts      THEN offset_instant
            WHEN off IS NOT NULL                                        THEN NULL
            WHEN is_gap OR is_overlap                                   THEN NULL
            ELSE guess
        END,
        CASE
            WHEN local_ts IS NULL                                       THEN 'UNPARSEABLE_TIMESTAMP'
            WHEN zone IS NULL                                           THEN 'UNKNOWN_ZONE'
            WHEN off IS NOT NULL AND offset_instant IS NULL             THEN 'UNPARSEABLE_OFFSET'
            WHEN off IS NOT NULL
                 AND (offset_instant AT TIME ZONE zone) <> local_ts     THEN 'TZ_OFFSET_CONFLICT'
            WHEN off IS NOT NULL                                        THEN NULL
            WHEN is_gap                                                 THEN 'NONEXISTENT_LOCAL_TIME'
            WHEN is_overlap                                             THEN 'AMBIGUOUS_LOCAL_TIME'
        END
    FROM checks;
$$;
