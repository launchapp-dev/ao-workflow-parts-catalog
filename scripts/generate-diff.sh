#!/usr/bin/env bash
# generate-diff.sh — generate a structured catalog diff for the current ECO
# Usage: bash scripts/generate-diff.sh [eco-id]
# Compares current catalog state against last-published-snapshot.json

set -euo pipefail

ECO_ID="${1:-UNKNOWN}"
CATALOG_DIR="data/catalog"
SNAPSHOT_FILE="data/last-published-snapshot.json"
DIFFS_DIR="data/diffs"
FITMENT_FILE="data/fitment-matrix.json"
SUPERSESSION_FILE="data/supersession-chains.json"

mkdir -p "$DIFFS_DIR"

DIFF_FILE="$DIFFS_DIR/${ECO_ID}.json"

echo "=== Generating Catalog Diff for $ECO_ID ==="

# Build current catalog inventory
CURRENT_PARTS=()
if [ -d "$CATALOG_DIR" ]; then
  while IFS= read -r part_dir; do
    part_number=$(basename "$part_dir")
    CURRENT_PARTS+=("$part_number")
  done < <(find "$CATALOG_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null || true)
fi

echo "Current catalog parts: ${#CURRENT_PARTS[@]}"

# If no snapshot exists, create initial snapshot record
if [ ! -f "$SNAPSHOT_FILE" ]; then
  echo "No previous snapshot found — treating as initial publish"
  if command -v jq &>/dev/null; then
    jq -n \
      --arg eco_id "$ECO_ID" \
      --arg generated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --argjson added_parts "$(printf '%s\n' "${CURRENT_PARTS[@]}" | jq -R . | jq -s .)" \
      '{
        eco_id: $eco_id,
        generated_at: $generated_at,
        is_initial: true,
        added_parts: $added_parts,
        modified_parts: [],
        superseded_parts: [],
        removed_fitments: [],
        new_fitments: []
      }' > "$DIFF_FILE"
    # Save current state as new snapshot
    jq -n \
      --argjson parts "$(printf '%s\n' "${CURRENT_PARTS[@]}" | jq -R . | jq -s .)" \
      --arg snapshot_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '{snapshot_at: $snapshot_at, parts: $parts}' > "$SNAPSHOT_FILE"
  else
    echo '{"eco_id":"'"$ECO_ID"'","generated_at":"'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'","is_initial":true,"added_parts":[],"modified_parts":[],"superseded_parts":[],"removed_fitments":[],"new_fitments":[]}' > "$DIFF_FILE"
  fi
  echo "Diff written to $DIFF_FILE"
  exit 0
fi

# Compare current catalog against snapshot
if command -v jq &>/dev/null; then
  SNAPSHOT_PARTS=$(jq -r '.parts[]' "$SNAPSHOT_FILE" 2>/dev/null | sort)
  CURRENT_PARTS_SORTED=$(printf '%s\n' "${CURRENT_PARTS[@]}" | sort)

  ADDED=$(comm -13 <(echo "$SNAPSHOT_PARTS") <(echo "$CURRENT_PARTS_SORTED") | jq -R . | jq -s .)
  REMOVED=$(comm -23 <(echo "$SNAPSHOT_PARTS") <(echo "$CURRENT_PARTS_SORTED") | jq -R . | jq -s .)

  # Get superseded parts from supersession file
  SUPERSEDED="[]"
  if [ -f "$SUPERSESSION_FILE" ]; then
    SUPERSEDED=$(jq '[to_entries[] | select(.value.eco_id == "'"$ECO_ID"'") | .key]' "$SUPERSESSION_FILE" 2>/dev/null || echo "[]")
  fi

  # Get new fitments from fitment matrix (parts added since snapshot)
  NEW_FITMENTS="[]"
  if [ -f "$FITMENT_FILE" ]; then
    NEW_FITMENTS=$(jq '[
      to_entries[] |
      select(.value.fitments != null) |
      .value.fitments[] |
      select(.added_by_eco == "'"$ECO_ID"'") |
      {part: .part_number, platform: .platform, years: .years}
    ] // []' "$FITMENT_FILE" 2>/dev/null || echo "[]")
  fi

  jq -n \
    --arg eco_id "$ECO_ID" \
    --arg generated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson added_parts "$ADDED" \
    --argjson removed_parts "$REMOVED" \
    --argjson superseded_parts "$SUPERSEDED" \
    --argjson new_fitments "$NEW_FITMENTS" \
    '{
      eco_id: $eco_id,
      generated_at: $generated_at,
      added_parts: $added_parts,
      modified_parts: [],
      superseded_parts: $superseded_parts,
      removed_parts: $removed_parts,
      new_fitments: $new_fitments,
      removed_fitments: []
    }' > "$DIFF_FILE"

  # Update snapshot
  jq -n \
    --argjson parts "$(echo "$CURRENT_PARTS_SORTED" | jq -R . | jq -s .)" \
    --arg snapshot_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{snapshot_at: $snapshot_at, parts: $parts}' > "$SNAPSHOT_FILE"

  echo "Diff written to $DIFF_FILE"
  echo "Snapshot updated"
else
  echo "WARN: jq not available — writing minimal diff"
  echo '{"eco_id":"'"$ECO_ID"'","generated_at":"'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'","note":"jq unavailable — manual diff required"}' > "$DIFF_FILE"
fi

echo "=== Diff generation complete ==="
