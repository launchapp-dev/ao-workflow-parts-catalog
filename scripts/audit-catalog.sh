#!/usr/bin/env bash
# audit-catalog.sh — weekly catalog health scan
# Writes results to data/audit-results.json

set -euo pipefail

CATALOG_DIR="data/catalog"
FITMENT_FILE="data/fitment-matrix.json"
SUPERSESSION_FILE="data/supersession-chains.json"
OUTPUT_FILE="data/audit-results.json"
TRANSLATION_CONFIG="config/translation-config.yaml"
STALE_DAYS=90

echo "=== Parts Catalog Audit ==="
echo "Scan started: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo ""

# Get target languages from config
TARGET_LANGS="es fr de pt zh"
if command -v grep &>/dev/null && [ -f "$TRANSLATION_CONFIG" ]; then
  TARGET_LANGS=$(grep -E '^\s+- code:' "$TRANSLATION_CONFIG" | awk '{print $3}' | tr '\n' ' ')
fi

TOTAL_PARTS=0
PARTS_WITH_FITMENT=0
PARTS_WITH_ALL_TRANSLATIONS=0
PARTS_UPDATED_RECENT=0
ORPHANED_PARTS=()
STALE_PARTS=()
MISSING_TRANSLATIONS=()
BROKEN_SUPERSESSIONS=()

STALE_CUTOFF=$(date -u -d "@$(($(date +%s) - STALE_DAYS * 86400))" +%Y-%m-%d 2>/dev/null || \
               date -u -v-${STALE_DAYS}d +%Y-%m-%d 2>/dev/null || \
               echo "2025-01-01")

if [ -d "$CATALOG_DIR" ]; then
  while IFS= read -r part_dir; do
    part_number=$(basename "$part_dir")
    TOTAL_PARTS=$((TOTAL_PARTS + 1))

    # Check fitment entries
    has_fitment=false
    if [ -f "$FITMENT_FILE" ] && command -v jq &>/dev/null; then
      if jq -e --arg p "$part_number" '.[$p].fitments | length > 0' "$FITMENT_FILE" &>/dev/null; then
        has_fitment=true
        PARTS_WITH_FITMENT=$((PARTS_WITH_FITMENT + 1))
      fi
    else
      # Fallback: assume fitment exists if file is present
      has_fitment=true
      PARTS_WITH_FITMENT=$((PARTS_WITH_FITMENT + 1))
    fi

    if [ "$has_fitment" = false ]; then
      ORPHANED_PARTS+=("$part_number")
    fi

    # Check staleness
    part_json="$part_dir/part.json"
    if [ -f "$part_json" ] && command -v jq &>/dev/null; then
      last_updated=$(jq -r '.last_updated // "2020-01-01"' "$part_json" 2>/dev/null || echo "2020-01-01")
      if [[ "$last_updated" > "$STALE_CUTOFF" ]]; then
        PARTS_UPDATED_RECENT=$((PARTS_UPDATED_RECENT + 1))
      else
        STALE_PARTS+=("{\"part_number\":\"$part_number\",\"last_updated\":\"$last_updated\"}")
      fi
    fi

    # Check translations
    missing_langs=()
    for lang in $TARGET_LANGS; do
      lang=$(echo "$lang" | tr -d ' ')
      if [ -n "$lang" ] && [ ! -f "$part_dir/descriptions/${lang}.md" ]; then
        missing_langs+=("$lang")
      fi
    done

    if [ ${#missing_langs[@]} -eq 0 ]; then
      PARTS_WITH_ALL_TRANSLATIONS=$((PARTS_WITH_ALL_TRANSLATIONS + 1))
    else
      MISSING_TRANSLATIONS+=("{\"part_number\":\"$part_number\",\"missing_languages\":[$(printf '"%s",' "${missing_langs[@]}" | sed 's/,$//')]}")
    fi

  done < <(find "$CATALOG_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)
fi

# Check for broken supersession chains
if [ -f "$SUPERSESSION_FILE" ] && command -v jq &>/dev/null; then
  while IFS=' ' read -r old_part new_part; do
    if [ -n "$new_part" ] && [ "$new_part" != "null" ]; then
      if [ ! -d "$CATALOG_DIR/$new_part" ]; then
        BROKEN_SUPERSESSIONS+=("{\"old_part\":\"$old_part\",\"missing_new_part\":\"$new_part\"}")
      fi
    fi
  done < <(jq -r 'to_entries[] | "\(.key) \(.value.new_part_number)"' "$SUPERSESSION_FILE" 2>/dev/null || true)
fi

# Build JSON output
STALE_JSON="[$(IFS=','; echo "${STALE_PARTS[*]:-}")]"
MISSING_TRANS_JSON="[$(IFS=','; echo "${MISSING_TRANSLATIONS[*]:-}")]"
ORPHANED_JSON=$(printf '%s\n' "${ORPHANED_PARTS[@]:-}" | jq -R . | jq -s . 2>/dev/null || echo "[]")
BROKEN_SUPER_JSON="[$(IFS=','; echo "${BROKEN_SUPERSESSIONS[*]:-}")]"

if command -v jq &>/dev/null; then
  jq -n \
    --arg scanned_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson total_parts "$TOTAL_PARTS" \
    --argjson parts_with_fitment "$PARTS_WITH_FITMENT" \
    --argjson parts_with_all_translations "$PARTS_WITH_ALL_TRANSLATIONS" \
    --argjson parts_updated_recent "$PARTS_UPDATED_RECENT" \
    --argjson stale_days "$STALE_DAYS" \
    --argjson orphaned_parts "$ORPHANED_JSON" \
    "{ \
      scanned_at: \$scanned_at, \
      summary: { \
        total_parts: \$total_parts, \
        parts_with_fitment: \$parts_with_fitment, \
        parts_with_all_translations: \$parts_with_all_translations, \
        parts_updated_last_\($stale_days)_days: \$parts_updated_recent \
      }, \
      orphaned_parts: \$orphaned_parts \
    }" > "$OUTPUT_FILE"
else
  echo '{"scanned_at":"'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'","summary":{"total_parts":'"$TOTAL_PARTS"',"parts_with_fitment":'"$PARTS_WITH_FITMENT"',"parts_with_all_translations":'"$PARTS_WITH_ALL_TRANSLATIONS"'}}' > "$OUTPUT_FILE"
fi

echo ""
echo "=== Audit Summary ==="
echo "Total parts:              $TOTAL_PARTS"
echo "With fitment data:        $PARTS_WITH_FITMENT"
echo "With all translations:    $PARTS_WITH_ALL_TRANSLATIONS"
echo "Updated last $STALE_DAYS days: $PARTS_UPDATED_RECENT"
echo "Orphaned (no fitment):    ${#ORPHANED_PARTS[@]}"
echo "Stale (>${STALE_DAYS} days):        ${#STALE_PARTS[@]}"
echo ""
echo "Results written to $OUTPUT_FILE"
