#!/usr/bin/env bash
# find-untranslated.sh — scan catalog for missing translations
# Writes data/translation-queue.json

set -euo pipefail

CATALOG_DIR="data/catalog"
TRANSLATION_CONFIG="config/translation-config.yaml"
OUTPUT_FILE="data/translation-queue.json"

echo "=== Finding Untranslated Parts ==="

# Get target languages
TARGET_LANGS="es fr de pt zh"
if command -v grep &>/dev/null && [ -f "$TRANSLATION_CONFIG" ]; then
  TARGET_LANGS=$(grep -E '^\s+- code:' "$TRANSLATION_CONFIG" | awk '{print $3}' | tr '\n' ' ')
fi

echo "Target languages: $TARGET_LANGS"
echo ""

QUEUE_ITEMS=()
TOTAL_MISSING=0

if [ -d "$CATALOG_DIR" ]; then
  while IFS= read -r part_dir; do
    part_number=$(basename "$part_dir")

    # Skip if no English description exists (nothing to translate)
    if [ ! -f "$part_dir/description-en.md" ]; then
      continue
    fi

    missing_langs=()
    for lang in $TARGET_LANGS; do
      lang=$(echo "$lang" | tr -d ' ')
      if [ -n "$lang" ] && [ ! -f "$part_dir/descriptions/${lang}.md" ]; then
        missing_langs+=("\"$lang\"")
        TOTAL_MISSING=$((TOTAL_MISSING + 1))
      fi
    done

    if [ ${#missing_langs[@]} -gt 0 ]; then
      langs_json="[$(IFS=','; echo "${missing_langs[*]}")]"
      QUEUE_ITEMS+=("{\"part_number\":\"$part_number\",\"source_file\":\"data/catalog/$part_number/description-en.md\",\"missing_languages\":$langs_json}")
    fi

  done < <(find "$CATALOG_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)
fi

QUEUE_JSON="[$(IFS=','; echo "${QUEUE_ITEMS[*]:-}")]"
QUEUE_COUNT=${#QUEUE_ITEMS[@]}

# Write output
if command -v jq &>/dev/null; then
  echo "$QUEUE_JSON" | jq \
    --arg generated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson total_missing_translations "$TOTAL_MISSING" \
    '{generated_at: $generated_at, total_parts_needing_translation: (. | length), total_missing_translations: $total_missing_translations, queue: .}' \
    > "$OUTPUT_FILE"
else
  echo '{"generated_at":"'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'","total_parts_needing_translation":'"$QUEUE_COUNT"',"queue":'"$QUEUE_JSON"'}' > "$OUTPUT_FILE"
fi

echo "Parts needing translation: $QUEUE_COUNT"
echo "Total missing translations: $TOTAL_MISSING"
echo "Queue written to $OUTPUT_FILE"
