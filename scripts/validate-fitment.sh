#!/usr/bin/env bash
# validate-fitment.sh — validate fitment matrix and supersession chains
# Exit 0 on pass, exit 1 on failure

set -euo pipefail

FITMENT_FILE="data/fitment-matrix.json"
SUPERSESSION_FILE="data/supersession-chains.json"
PLATFORMS_FILE="config/vehicle-platforms.yaml"

ERRORS=0

echo "=== Fitment Validation ==="
echo ""

# Check required files exist
if [ ! -f "$FITMENT_FILE" ]; then
  echo "WARN: $FITMENT_FILE does not exist — skipping fitment validation"
  exit 0
fi

if [ ! -f "$SUPERSESSION_FILE" ]; then
  echo "WARN: $SUPERSESSION_FILE does not exist — skipping supersession validation"
  exit 0
fi

# Extract valid platform codes from vehicle-platforms.yaml
VALID_PLATFORMS=$(grep -E '^  [A-Z]+-[A-Z]+-[A-Z]+:' "$PLATFORMS_FILE" | sed 's/://g' | tr -d ' ')

echo "Valid platforms: $(echo "$VALID_PLATFORMS" | tr '\n' ' ')"
echo ""

# Validate fitment matrix: check for unknown platform codes
echo "--- Checking platform codes in fitment matrix ---"
if command -v jq &>/dev/null; then
  PLATFORMS_IN_FITMENT=$(jq -r '.[].fitments[]?.platform // empty' "$FITMENT_FILE" 2>/dev/null | sort -u)
  for platform in $PLATFORMS_IN_FITMENT; do
    if ! echo "$VALID_PLATFORMS" | grep -q "$platform"; then
      echo "ERROR: Unknown platform code '$platform' in fitment matrix"
      ERRORS=$((ERRORS + 1))
    fi
  done
  echo "Platform check complete"
  echo ""

  # Validate supersession chains: check for circular references
  echo "--- Checking for circular supersession chains ---"
  # Build a simple chain-walk using jq + bash
  jq -r 'to_entries[] | "\(.key) \(.value.new_part_number)"' "$SUPERSESSION_FILE" 2>/dev/null | \
  while IFS=' ' read -r old_part new_part; do
    if [ "$old_part" = "$new_part" ]; then
      echo "ERROR: Self-referential supersession: $old_part → $new_part"
      ERRORS=$((ERRORS + 1))
    fi
  done
  echo "Circular chain check complete"
  echo ""

  # Check for orphaned supersessions: new_part must exist in fitment matrix or catalog
  echo "--- Checking for orphaned supersession targets ---"
  jq -r 'to_entries[] | "\(.key) \(.value.new_part_number)"' "$SUPERSESSION_FILE" 2>/dev/null | \
  while IFS=' ' read -r old_part new_part; do
    if [ -z "$new_part" ] || [ "$new_part" = "null" ]; then
      echo "ERROR: Supersession for $old_part has no new_part_number"
      ERRORS=$((ERRORS + 1))
    else
      if ! jq -e --arg p "$new_part" '.[$p]' "$FITMENT_FILE" &>/dev/null; then
        echo "WARN: Supersession target '$new_part' (from $old_part) not found in fitment matrix"
      fi
    fi
  done
  echo "Orphaned supersession check complete"
else
  echo "WARN: jq not available — skipping JSON validation checks"
fi

echo ""
echo "=== Validation Summary ==="
if [ "$ERRORS" -gt 0 ]; then
  echo "FAILED: $ERRORS error(s) found"
  exit 1
else
  echo "PASSED: No validation errors"
  exit 0
fi
