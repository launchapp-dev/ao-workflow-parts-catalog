# Parts Catalog Management Pipeline — Agent Context

## What This Project Does

This is an automotive parts catalog management system that processes Engineering Change Orders (ECOs)
through a multi-agent pipeline. When engineers issue a change order (new part design, supersession,
spec change), this system automatically propagates those changes through the entire catalog:
fitment data, multilingual descriptions, dealer bulletins, and quality validation.

## Key Conventions

### Part Numbers
OEM format: `{CATEGORY}-{SUBCATEGORY}-{NUMBER}` or `{CATEGORY}-{SUBCATEGORY}-{NUMBER}-{REVISION}`
Examples: `BRK-RC-4420`, `BRK-RC-4420-A`, `SUSP-SL-2210`, `ENG-GK-8830`
Category codes are in `config/oem-specs.yaml`.

### Supersession
When a part is superseded, the OLD part number is kept in the fitment matrix with `active: false`
and an `end_date`. The NEW part number inherits ALL fitments from the old part. The supersession
relationship is recorded in `data/supersession-chains.json` as `{old_part: {new_part, eco_id, date}}`.

### Fitment Matrix
`data/fitment-matrix.json` maps part numbers to arrays of fitment entries:
```json
{
  "BRK-RC-4420-A": {
    "fitments": [
      {"platform": "P-SUV-MID", "years": [2024, 2025, 2026], "position": "rear-left", "active": true}
    ]
  }
}
```
Platform codes must match keys in `config/vehicle-platforms.yaml`.

### Catalog Structure
Each part gets its own directory under `data/catalog/{part-number}/`:
- `part.json` — machine-readable metadata (specs, cross-refs, last_updated)
- `description-en.md` — English description (canonical source for translations)
- `descriptions/{lang}.md` — translated descriptions (es, fr, de, pt, zh)

### Terminology
Always use terms from `config/oem-terminology.yaml`. Key examples:
- "brake caliper assembly" NOT "brake clamp"
- "shock absorber" NOT "shock" or "damper"
- "direct-fit replacement" NOT "bolt-on replacement"
- "torque specification" NOT "torque value"

### Output Artifacts
- Dealer bulletins go in `output/bulletins/{eco-id}.md`
- Publishing manifests go in `output/manifests/{eco-id}.json`
- Audit reports go in `output/reports/audit-{YYYY-MM-DD}.md`
- Recall reports go in `data/recalls/{eco-id}.json`

## Workflow Triggers

- **process-eco**: Triggered per ECO file dropped in `data/incoming-ecos/`
- **catalog-audit**: Runs automatically every Monday at 8:00 AM
- **bulk-translate**: Triggered on-demand when expanding to new markets

## Quality Gates

The `qa-reviewer` (Opus) is the final gate before any content reaches dealers.
OEM compliance score < 70 = reject (no rework). 70-89 = revise (up to 2 rework attempts). 90+ = publish.
Recall-related ECOs bypass the normal pipeline and go to `escalate-recall` immediately.

## Data Integrity Rules

1. Never delete fitment entries — mark `active: false` with `end_date`
2. Never delete part records from the catalog — update them
3. All platform codes must exist in `config/vehicle-platforms.yaml`
4. Supersession chains must be linear (no cycles, no orphans)
5. `data/publish-log.json` is append-only — never modify existing entries
