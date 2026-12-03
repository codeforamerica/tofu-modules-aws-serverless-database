#######################################
# Run a SQL statement against the database using the RDS Data API, retrying
# errors from concurrent catalog updates. Users are created and destroyed in
# parallel and update the same pg_default_acl rows (root's, and each write
# role's), so one can lose the race with "tuple concurrently updated", or a
# duplicate key when both insert the same row. A failed statement is rolled
# back, so it's safe to run again.
#
# Callers decide what a final failure means (fail the script, or log and
# carry on).
#
# Globals:
#   CLUSTER_ARN
#   REGION
#   SECRET_ARN
#   SQL_REDACT (optional)  Defaults to "true", which keeps the statement out
#                          of the failure log as it may contain sensitive
#                          information (e.g. a password). Set to "false" only
#                          where statements are known to be safe to log.
# Arguments:
#   Database to run the statement against, and the SQL statement to execute.
#   Optionally, whether to output the response, defaults to false.
# Outputs:
#   On failure, the SQL error message to stderr.
#   Optionally, the JSON response from the AWS CLI.
# Returns:
#   0 if the statement succeeds, 1 otherwise.
#######################################
run_sql_with_retry() {
  local database="$1"
  local sql="$2"
  local output_response="${3:-false}"

  local output
  local attempt
  for attempt in {1..5}; do
    if output=$(
      aws rds-data execute-statement \
        --region        "$REGION" \
        --resource-arn  "$CLUSTER_ARN" \
        --secret-arn    "$SECRET_ARN" \
        --database      "$database" \
        --sql           "$sql" \
        --output        json 2>&1
    ); then
      # On success, print the JSON output only if output_response is true. This
      # allows callers to capture the output if needed, but we don't want to
      # print it by default.
      if [ "$output_response" = true ]; then
        echo "$output"
      fi
      return 0
    fi

    grep -qE "tuple concurrently updated|duplicate key value violates unique constraint \"pg_default_acl" <<< "$output" || break
    sleep "$attempt"
  done

  if [ "${SQL_REDACT:-true}" = true ]; then
    echo "Error running SQL against database \"$database\": (statement redacted; may contain sensitive information)" >&2
  else
    echo "Error running SQL against database \"$database\":" >&2
    echo "$sql" >&2
  fi
  echo "AWS CLI output:" >&2
  echo "$output" >&2
  return 1
}
