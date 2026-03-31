# Parts Catalog Management Pipeline

Processes Engineering Change Orders (ECOs) through a multi-agent pipeline: parse → classify impact → update fitment matrices → generate multilingual descriptions → validate against OEM specs → publish dealer bulletins. Tracks part supersession chains and runs weekly catalog health audits.

## Workflow Diagram

```
                    ┌─────────────────────────────────┐
                    │         Queue: ECO file          │
                    └────────────────┬────────────────┘
                                     │
                              ┌──────▼──────┐
                              │  parse-eco  │ eco-processor (Haiku)
                              └──────┬──────┘
                                     │
                           ┌─────────▼─────────┐
                           │  classify-impact   │ eco-processor (Haiku)
                           └──┬──────┬──────┬──┘
                              │      │      │
                    minor-update  major-revision  recall-related
                              │      │      │
                              └──────┤      │
                                     │      ▼
                              ┌──────▼─┐  ┌─────────────────┐
                              │update- │  │ escalate-recall  │ qa-reviewer (Opus)
                              │fitment │  │ → data/recalls/  │
                              └──┬─────┘  └─────────────────┘
                                 │
                        ┌────────▼────────┐
                        │validate-fitment │ (command: validate-fitment.sh)
                        └────────┬────────┘
                                 │
                        ┌────────▼────────┐
                        │generate-content │ content-generator (Sonnet)
                        └────────┬────────┘
                                 │
                        ┌────────▼────────┐
                        │translate-content│ translator (Haiku)
                        └────────┬────────┘
                                 │
                        ┌────────▼────────┐
                        │ review-quality  │ qa-reviewer (Opus)
                        └──┬──────┬───────┘
                           │      │
                         publish  revise ──────────────────┐
                           │                               │
                           │                    (max 2 rework attempts)
                  ┌────────▼─────────┐                    │
                  │generate-catalog- │ (command: diff.sh)  │
                  │      diff        │                    │
                  └────────┬─────────┘          ◄─────────┘
                           │
                  ┌────────▼─────────┐
                  │  publish-update  │ publisher (Haiku)
                  └──────────────────┘
                           │
                    dealer bulletins +
                    publishing manifests


  Weekly (Monday 8am):                   On-demand:
  ┌─────────────────┐               ┌──────────────────────┐
  │  scan-catalog   │ (command)     │ identify-untranslated│ (command)
  └────────┬────────┘               └──────────┬───────────┘
           │                                   │
  ┌────────▼────────┐               ┌──────────▼───────────┐
  │  analyze-gaps   │ fitment (Snt) │  batch-translate     │ translator (Haiku)
  └────────┬────────┘               └──────────┬───────────┘
           │                                   │
  ┌────────▼────────┐               ┌──────────▼───────────┐
  │compile-audit-   │ publisher     │ verify-translations  │ qa-reviewer (Opus)
  │    report       │               └──────────────────────┘
  └─────────────────┘                  rework → batch-translate
```

## Quick Start

```bash
cd examples/parts-catalog
ao daemon start

# Process an ECO (drop a YAML file in data/incoming-ecos/ first)
ao queue enqueue \
  --title "ECO-2026-0847" \
  --description "Rear brake caliper redesign — improved cooling fins" \
  --workflow-ref process-eco

# Bulk translate catalog to new markets
ao queue enqueue \
  --title "bulk-translate-q2-2026" \
  --description "Translate all untranslated parts to ES, FR, DE, PT, ZH" \
  --workflow-ref bulk-translate

# Watch live
ao daemon stream --pretty
```

The `catalog-audit` workflow runs automatically every Monday at 8:00 AM.

## Agents

| Agent | Model | Role |
|---|---|---|
| **eco-processor** | claude-haiku-4-5 | Parses ECO YAML, extracts structured change data, classifies impact level (minor-update / major-revision / recall-related) |
| **fitment-analyst** | claude-sonnet-4-6 | Updates `data/fitment-matrix.json` and `data/supersession-chains.json`, validates platform codes |
| **content-generator** | claude-sonnet-4-6 | Creates technical part descriptions in `data/catalog/`, follows OEM terminology and description templates |
| **translator** | claude-haiku-4-5 | Translates English descriptions to ES, FR, DE, PT, ZH using OEM-approved glossary |
| **qa-reviewer** | claude-opus-4-6 | Final quality gate — validates OEM spec compliance, fitment accuracy, translation quality, and recall impact |
| **publisher** | claude-haiku-4-5 | Generates dealer service bulletins, publishing manifests, and weekly audit reports |

## AO Features Demonstrated

| Feature | Where |
|---|---|
| **Multi-model routing** | Haiku (fast extraction/translation), Sonnet (content/fitment), Opus (quality review) |
| **Decision contracts** | `classify-impact` (3 verdicts: minor/major/recall), `review-quality` (publish/revise/reject), `verify-translations` |
| **Phase routing** | Recall-related ECOs branch to `escalate-recall` and terminate; normal flow continues to publish |
| **Rework loops** | `review-quality → generate-content` (max 2 attempts), `verify-translations → batch-translate` |
| **Output contracts** | Structured fitment matrices, supersession chain JSON, catalog diff JSON |
| **Command phases** | `validate-fitment.sh`, `generate-diff.sh`, `audit-catalog.sh`, `find-untranslated.sh` |
| **Scheduled automation** | `catalog-audit` runs every Monday at 8:00 AM |
| **Multiple workflows** | `process-eco` (triggered), `catalog-audit` (scheduled), `bulk-translate` (on-demand) |
| **Domain config** | OEM specs, vehicle platforms, terminology glossaries, translation config as YAML |

## Requirements

### MCP Servers (auto-installed via npx)
- `@modelcontextprotocol/server-filesystem` — file read/write for all agents
- `@modelcontextprotocol/server-sequential-thinking` — structured reasoning for qa-reviewer

### CLI Tools
- `bash` — for command phase scripts
- `jq` — for JSON processing in scripts (install: `brew install jq` or `apt install jq`)

### API Keys
None required — all processing is done via Claude models.

### Input: ECO Files
Drop YAML files matching the schema in `data/incoming-ecos/`. See `ECO-2026-0847.yaml` for an example.

## Directory Structure

```
examples/parts-catalog/
├── .ao/workflows/
│   ├── agents.yaml            # 6 agents: eco-processor, fitment-analyst, content-generator, translator, qa-reviewer, publisher
│   ├── phases.yaml            # 16 phases across 3 workflows
│   ├── workflows.yaml         # process-eco, catalog-audit, bulk-translate
│   ├── mcp-servers.yaml       # filesystem + sequential-thinking
│   └── schedules.yaml         # weekly-audit (Monday 8am)
├── config/
│   ├── vehicle-platforms.yaml # Supported year/make/model combinations
│   ├── oem-specs.yaml         # Part numbering rules, compliance requirements
│   ├── oem-terminology.yaml   # Approved technical terms by category
│   ├── description-templates.yaml  # Templates per part category
│   └── translation-config.yaml    # Languages, glossary, locale rules
├── scripts/
│   ├── validate-fitment.sh    # Validates fitment matrix integrity
│   ├── generate-diff.sh       # Generates catalog diff per ECO
│   ├── audit-catalog.sh       # Weekly health scan
│   └── find-untranslated.sh   # Identifies missing translations
├── data/
│   ├── incoming-ecos/         # Input: ECO YAML files
│   ├── catalog/               # Generated: {part-number}/part.json + descriptions/
│   ├── fitment-matrix.json    # Master fitment/compatibility database
│   ├── supersession-chains.json  # Part supersession history
│   ├── publish-log.json       # Publication audit trail
│   ├── last-published-snapshot.json  # Baseline for diff generation
│   ├── diffs/                 # ECO catalog diffs
│   └── recalls/               # Recall impact reports
├── output/
│   ├── bulletins/             # Dealer service bulletins (.md)
│   ├── manifests/             # Publishing manifests (.json)
│   └── reports/               # Weekly audit reports (.md)
├── CLAUDE.md
└── README.md
```
