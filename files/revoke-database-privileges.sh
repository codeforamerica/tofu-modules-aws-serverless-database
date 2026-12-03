#######################################
# Revoke whatever the user holds in one database, as a single DO block (one
# transaction). Depends on run_sql being defined.
#
# root has no privileges on objects a write role owns, and ALTER DEFAULT
# PRIVILEGES FOR ROLE requires the target role's privileges. root borrows
# membership in each write role and gives it back in the same transaction,
# so the membership is never committed. A committed membership in a role
# holding rds_iam would lock root out. If anything fails, the whole block roll
# back, membership included.
#
# Only objects the user actually has privileges on are touched. A blanket
# REVOKE ... ON ALL TABLES fails on any table root has no privileges on,
# such as another app's tables on a shared cluster. Schemas and write roles
# that don't exist are skipped: Postgres drops default privileges along with
# their schema, and won't drop a role that still has any.
#
# Globals:
#   DEFAULT_PRIVILEGES_FOR_ROLES_CSV
#   SCHEMAS_CSV
#   USERNAME
# Arguments:
#   Database to run the statement against.
# Outputs:
#   The SQL error message if the statement fails.
# Returns:
#   0 in all cases (see run_sql).
#######################################
revoke_database_privileges() {
  local database="$1"

  run_sql "$database" "DO \$\$
DECLARE
  u text := '$USERNAME';
  uid oid := (SELECT oid FROM pg_roles WHERE rolname = '$USERNAME');
  roles text[] := ARRAY(
    SELECT rolname FROM pg_roles
    WHERE rolname = ANY(string_to_array('$DEFAULT_PRIVILEGES_FOR_ROLES_CSV', ','))
  );
  r text;
  s text;
  t text;
  rel record;
BEGIN
  IF uid IS NULL THEN
    RETURN;
  END IF;

  FOREACH r IN ARRAY roles LOOP
    EXECUTE format('GRANT %I TO CURRENT_USER', r);
  END LOOP;

  IF EXISTS (
    SELECT FROM pg_database d CROSS JOIN LATERAL aclexplode(d.datacl) a
    WHERE d.datname = current_database() AND a.grantee = uid
  ) THEN
    EXECUTE format('REVOKE ALL PRIVILEGES ON DATABASE %I FROM %I', current_database(), u);
  END IF;

  FOREACH s IN ARRAY string_to_array('$SCHEMAS_CSV', ',') LOOP
    CONTINUE WHEN NOT EXISTS (SELECT FROM pg_namespace WHERE nspname = s);

    IF EXISTS (
      SELECT FROM pg_namespace n CROSS JOIN LATERAL aclexplode(n.nspacl) a
      WHERE n.nspname = s AND a.grantee = uid
    ) THEN
      EXECUTE format('REVOKE ALL PRIVILEGES ON SCHEMA %I FROM %I', s, u);
    END IF;

    FOR rel IN
      SELECT DISTINCT c.oid::regclass AS name, c.relkind = 'S' AS is_sequence
      FROM pg_class c CROSS JOIN LATERAL aclexplode(c.relacl) a
      WHERE c.relnamespace = (SELECT oid FROM pg_namespace WHERE nspname = s)
        AND a.grantee = uid
    LOOP
      EXECUTE format(
        'REVOKE ALL PRIVILEGES ON %s %s FROM %I',
        CASE WHEN rel.is_sequence THEN 'SEQUENCE' ELSE 'TABLE' END, rel.name, u
      );
    END LOOP;

    FOREACH t IN ARRAY ARRAY['TABLES', 'SEQUENCES'] LOOP
      EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA %I REVOKE ALL PRIVILEGES ON %s FROM %I', s, t, u);
      FOREACH r IN ARRAY roles LOOP
        EXECUTE format('ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA %I REVOKE ALL PRIVILEGES ON %s FROM %I', r, s, t, u);
      END LOOP;
    END LOOP;
  END LOOP;

  FOREACH r IN ARRAY roles LOOP
    EXECUTE format('REVOKE %I FROM CURRENT_USER', r);
  END LOOP;
END\$\$;"
}
