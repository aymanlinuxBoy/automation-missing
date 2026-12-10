#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Teams Workflows Webhook (HARD-CODED)
# ============================================================
TEAMS_WEBHOOK_URL="https://defaultf0fd7909cd134779b0f95ced6b7a2c.68.environment.api.powerplatform.com:443/powerautomate/automations/direct/workflows/ec8428ad7fc4485992a1ddb01badd1e7/triggers/manual/paths/invoke?api-version=1&sp=%2Ftriggers%2Fmanual%2Frun&sv=1.0&sig=UbKKGlFMMmWlBba9OA4LNuMGrlxxOM1tq3r2DC72c6I"

EVENT_DATA="$(cat)"

ENTITY_NAME="$(jq -r '.entity.metadata.name // "Unknown Entity"' <<<"$EVENT_DATA")"
NAMESPACE="$(jq -r '.entity.metadata.namespace // .metadata.namespace // "default"' <<<"$EVENT_DATA")"
CHECK_NAME="$(jq -r '.check.metadata.name // "Unknown Check"' <<<"$EVENT_DATA")"
CHECK_STATUS="$(jq -r '.check.status // -1' <<<"$EVENT_DATA")"
CHECK_STATE="$(jq -r '.check.state // "unknown"' <<<"$EVENT_DATA")"
CHECK_OUTPUT="$(jq -r '.check.output // "No output"' <<<"$EVENT_DATA")"
OCCURRENCES="$(jq -r '.check.occurrences // 0' <<<"$EVENT_DATA")"
EXECUTED="$(jq -r '.check.executed // .timestamp // 0' <<<"$EVENT_DATA")"

case "$CHECK_STATUS" in
  0) STATUS="OK" ;;
  1) STATUS="WARNING" ;;
  2) STATUS="CRITICAL" ;;
  *) STATUS="UNKNOWN" ;;
esac

# Build a readable message (markdown-friendly)
TEXT="$(
  jq -n \
    --arg status "$STATUS" \
    --arg ns "$NAMESPACE" \
    --arg entity "$ENTITY_NAME" \
    --arg check "$CHECK_NAME" \
    --arg state "$CHECK_STATE" \
    --arg occ "$OCCURRENCES" \
    --arg exec "$EXECUTED" \
    --arg out "$CHECK_OUTPUT" \
'{
  "text": (
    "**Status:** " + $status + "\n\n" +
    "**Namespace:** " + $ns + "\n\n" +
    "**Entity:** " + $entity + "\n\n" +
    "**Check:** " + $check + "\n\n" +
    "**State:** " + $state + "\n\n" +
    "**Output:**\n" +
    $out
  )
}'
)"
curl -fsS -H "Content-Type: application/json" -d "$TEXT" "$TEAMS_WEBHOOK_URL" >/dev/null
