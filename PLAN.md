# Parts Catalog Management Pipeline — Build Plan

## Overview

Automotive parts catalog pipeline that processes Engineering Change Orders (ECOs),
updates fitment matrices, generates multilingual descriptions, validates against OEM
specs, and publishes to dealer networks. Tracks part supersession chains across revisions.

---

## Agents (6)

| Agent | Model | Role |
|---|---|---|
| **eco-processor** | claude-haiku-4-5 | Parses ECO documents, extracts structured change data, classifies impact level |
| **fitment-analyst** | claude-sonnet-4-6 | Updates fitment/compatibility matrices, manages supersession chains |
| **content-generator** | claude-sonnet-4-6 | Creates/updates technical part descriptions, generates diagram specifications |
| **translator** | claude-haiku-4-5 | Translates part descriptions to target languages (ES, FR, DE, PT, ZH) |
| **qa-reviewer** | claude-opus-4-6 | Deep quality review — validates OEM spec compliance, cross-references fitment accuracy |
| **publisher** | claude-haiku-4-5 | Generates catalog diffs, dealer bulletins, and publishing manifests |

### MCP Servers Used by Agents

- **filesystem** — all agents read/write JSON/YAML data files
- **sequential-thinking** — qa-reviewer uses for multi-step OEM validation reasoning

---

## Workflows (3)

### 1. `process-eco` (primary — triggered per ECO)

Main pipeline: ECO in → validated catalog update out.

**Phases:**

1. **parse-eco** (agent: eco-processor)
   - Read incoming ECO from `data/incoming-ecos/`
   - Extract: affected part numbers, change type, effective date, superseded parts, engineering notes
   - Output contract: `eco_id`, `affected_parts[]`, `change_type`, `effective_date`, `supersedes[]`, `engineering_notes`

2. **classify-impact** (agent: eco-processor)
   - Decision contract: `verdict` (minor-update | major-revision | recall-related), `reasoning`, `affected_vehicle_count`
   - Reads parsed ECO + existing fitment data to assess blast radius
   - **Routing:**
     - `minor-update` → update-fitment
     - `major-revision` → update-fitment
     - `recall-related` → escalate-recall (separate handling)

3. **escalate-recall** (agent: qa-reviewer)
   - Recall-related ECOs get immediate Opus-level review
   - Generates recall impact report with affected VINs/models
   - Writes to `data/recalls/` — does NOT proceed to normal catalog flow
   - Capabilities: writes_files, mutates_state

4. **update-fitment** (agent: fitment-analyst)
   - Update `data/fitment-matrix.json` with new compatibility data
   - Update `data/supersession-chains.json` if parts are superseded
   - Cross-reference against `config/vehicle-platforms.yaml` for valid year/make/model combos
   - Output contract: `updated_parts[]`, `new_fitments[]`, `removed_fitments[]`, `supersession_updates[]`

5. **validate-fitment** (command)
   - Script: `scripts/validate-fitment.sh`
   - Checks: no orphaned supersessions, no circular chains, no duplicate fitments
   - Validates all referenced vehicle platforms exist in config
   - Exits non-zero on validation failure (blocks pipeline)

6. **generate-content** (agent: content-generator)
   - Create/update part descriptions in `data/catalog/`
   - Each part gets: title, description, specifications table, installation notes, cross-references
   - Reads `config/description-templates.yaml` for formatting standards
   - Reads `config/oem-terminology.yaml` for correct technical terms
   - Output contract: `parts_updated[]`, `descriptions_generated`, `diagrams_specified`

7. **translate-content** (agent: translator)
   - Translate updated descriptions to all target languages
   - Reads `config/translation-config.yaml` for target languages and glossary
   - Writes to `data/catalog/{part-number}/descriptions/{lang}.md`
   - Preserves technical terms per OEM glossary (no creative translation of part names)

8. **review-quality** (agent: qa-reviewer)
   - Decision contract: `verdict` (publish | revise | reject), `issues[]`, `oem_compliance_score`
   - Validates against `config/oem-specs.yaml`
   - Checks fitment accuracy, description completeness, translation quality
   - **Routing:**
     - `publish` → generate-catalog-diff
     - `revise` → generate-content (rework loop, max 2 attempts)
     - `reject` → end (logs rejection reason)

9. **generate-catalog-diff** (command)
   - Script: `scripts/generate-diff.sh`
   - Compares current catalog state against last published version
   - Generates structured diff in `data/diffs/{eco-id}.json`
   - Includes: added parts, modified parts, superseded parts, removed fitments

10. **publish-update** (agent: publisher)
    - Generate dealer service bulletin in `output/bulletins/{eco-id}.md`
    - Generate publishing manifest in `output/manifests/{eco-id}.json`
    - Update `data/publish-log.json` with timestamp and summary
    - Capabilities: writes_files, requires_commit

### 2. `catalog-audit` (scheduled — weekly)

Periodic consistency check across entire catalog.

**Phases:**

1. **scan-catalog** (command)
   - Script: `scripts/audit-catalog.sh`
   - Checks: orphaned parts (no fitment), stale descriptions (>90 days), broken supersession chains
   - Outputs `data/audit-results.json`

2. **analyze-gaps** (agent: fitment-analyst)
   - Read audit results, identify critical gaps
   - Prioritize by vehicle popularity and dealer request frequency
   - Output contract: `critical_gaps[]`, `stale_parts[]`, `recommendations[]`

3. **compile-audit-report** (agent: publisher)
   - Generate weekly audit report in `output/reports/audit-{date}.md`
   - Include gap analysis, staleness metrics, action items

### 3. `bulk-translate` (on-demand)

Batch translation for catalog expansion to new markets.

**Phases:**

1. **identify-untranslated** (command)
   - Script: `scripts/find-untranslated.sh`
   - Scans catalog for parts missing translations in target languages
   - Outputs `data/translation-queue.json`

2. **batch-translate** (agent: translator)
   - Process translation queue in batches
   - Apply OEM glossary consistently across batch

3. **verify-translations** (agent: qa-reviewer)
   - Decision: `approve` | `rework` (max 2 attempts back to batch-translate)
   - Spot-check technical accuracy and glossary compliance

---

## Data Model

### Config Files (static — read-only reference)

| File | Content |
|---|---|
| `config/vehicle-platforms.yaml` | All supported year/make/model combinations with platform codes |
| `config/oem-specs.yaml` | OEM part numbering rules, spec validation criteria, compliance requirements |
| `config/oem-terminology.yaml` | Official technical terms by category (brakes, suspension, drivetrain, etc.) |
| `config/description-templates.yaml` | Templates for part descriptions by category |
| `config/translation-config.yaml` | Target languages, glossary terms, locale-specific formatting rules |

### Data Files (mutable — written by agents/scripts)

| File | Content | Writers |
|---|---|---|
| `data/incoming-ecos/{eco-id}.yaml` | Raw ECO documents | External input |
| `data/fitment-matrix.json` | Master fitment/compatibility matrix | fitment-analyst |
| `data/supersession-chains.json` | Part supersession history | fitment-analyst |
| `data/catalog/{part-number}/part.json` | Part metadata (specs, cross-refs) | content-generator |
| `data/catalog/{part-number}/description-en.md` | English description | content-generator |
| `data/catalog/{part-number}/descriptions/{lang}.md` | Translated descriptions | translator |
| `data/publish-log.json` | Publication history | publisher |
| `data/audit-results.json` | Latest audit scan results | audit-catalog.sh |
| `data/translation-queue.json` | Pending translations | find-untranslated.sh |
| `data/diffs/{eco-id}.json` | Catalog diffs per ECO | generate-diff.sh |
| `data/recalls/{eco-id}.json` | Recall impact reports | qa-reviewer |

### Output Files (generated artifacts)

| File | Content |
|---|---|
| `output/bulletins/{eco-id}.md` | Dealer service bulletins |
| `output/manifests/{eco-id}.json` | Publishing manifests for dealer systems |
| `output/reports/audit-{date}.md` | Weekly audit reports |

---

## Command Phase Scripts (4)

### `scripts/validate-fitment.sh`
- Read `data/fitment-matrix.json` and `data/supersession-chains.json`
- Validate: no circular supersessions, no orphaned references, all platforms valid
- Exit 0 on pass, exit 1 on fail with error details

### `scripts/generate-diff.sh`
- Compare current `data/catalog/` against `data/last-published-snapshot.json`
- Output structured diff to `data/diffs/`
- Uses jq for JSON diffing

### `scripts/audit-catalog.sh`
- Scan `data/catalog/` for completeness
- Check each part has: fitment entries, description, all required translations
- Flag parts not updated in >90 days
- Output `data/audit-results.json`

### `scripts/find-untranslated.sh`
- Scan `data/catalog/*/descriptions/` against target language list
- Output missing translations to `data/translation-queue.json`

---

## Schedules

| Schedule | Cron | Workflow |
|---|---|---|
| `weekly-audit` | `0 8 * * 1` (Monday 8am) | catalog-audit |

(`process-eco` and `bulk-translate` are triggered on-demand via queue)

---

## AO Features Demonstrated

1. **Multi-model routing** — Haiku for extraction/translation (fast, cheap), Sonnet for content generation and fitment analysis, Opus for quality review
2. **Multi-agent pipeline** — 6 specialized agents with clear domain responsibilities
3. **Decision contracts** — Impact classification (3 verdicts), quality review (3 verdicts), translation verification
4. **Output contracts** — Structured fitment matrices, supersession chains, catalog entries
5. **Phase routing** — Recall escalation branch, rework loops on quality rejection
6. **Command phases** — Fitment validation, catalog diffing, audit scanning, translation detection
7. **Rework loops** — Quality review can send back to content generation (max 2 attempts)
8. **Scheduled automation** — Weekly catalog audit
9. **Domain-driven config** — OEM specs, vehicle platforms, terminology glossaries as declarative YAML

---

## Sample Data

### Sample ECO (`data/incoming-ecos/ECO-2026-0847.yaml`)
```yaml
eco_id: ECO-2026-0847
title: "Rear brake caliper redesign — improved cooling fins"
effective_date: 2026-04-15
priority: standard
change_type: design-revision
affected_parts:
  - part_number: BRK-RC-4420
    description: "Rear brake caliper assembly, left"
    action: supersede
    new_part_number: BRK-RC-4420-A
  - part_number: BRK-RC-4421
    description: "Rear brake caliper assembly, right"
    action: supersede
    new_part_number: BRK-RC-4421-A
vehicle_applicability:
  - platform: P-SUV-MID
    years: [2024, 2025, 2026]
  - platform: P-TRUCK-FULL
    years: [2025, 2026]
engineering_notes: |
  Redesigned cooling fin geometry for 12% improved heat dissipation.
  Mounting points unchanged — direct bolt-on replacement.
  Pad compatibility: existing pads BRK-PAD-220 remain compatible.
  Torque spec unchanged: 95 Nm mounting bolts, 35 Nm bleed valve.
```

### Sample Vehicle Platforms (`config/vehicle-platforms.yaml`)
```yaml
platforms:
  P-SUV-MID:
    name: "Midsize SUV"
    years: [2022, 2023, 2024, 2025, 2026]
    makes:
      - make: "Apex Motors"
        models: ["Trailblazer X", "Trailblazer Sport"]
      - make: "Summit Auto"
        models: ["Ridgeline Pro"]
  P-TRUCK-FULL:
    name: "Full-Size Truck"
    years: [2023, 2024, 2025, 2026]
    makes:
      - make: "Apex Motors"
        models: ["Titan HD", "Titan Work"]
  P-SEDAN-COMP:
    name: "Compact Sedan"
    years: [2024, 2025, 2026]
    makes:
      - make: "Apex Motors"
        models: ["Civic LX", "Civic Sport"]
```

---

## Directory Structure

```
examples/parts-catalog/
├── .ao/workflows/
│   ├── agents.yaml
│   ├── phases.yaml
│   ├── workflows.yaml
│   ├── mcp-servers.yaml
│   └── schedules.yaml
├── config/
│   ├── vehicle-platforms.yaml
│   ├── oem-specs.yaml
│   ├── oem-terminology.yaml
│   ├── description-templates.yaml
│   └── translation-config.yaml
├── scripts/
│   ├── validate-fitment.sh
│   ├── generate-diff.sh
│   ├── audit-catalog.sh
│   └── find-untranslated.sh
├── data/
│   ├── incoming-ecos/
│   ├── catalog/
│   ├── diffs/
│   ├── recalls/
│   ├── fitment-matrix.json
│   ├── supersession-chains.json
│   ├── publish-log.json
│   └── last-published-snapshot.json
├── output/
│   ├── bulletins/
│   ├── manifests/
│   └── reports/
├── CLAUDE.md
└── README.md
```
