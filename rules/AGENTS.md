---
description: Guardrails, XML-first vs. MTune UIA standards, and multi-vehicle workflow rules for MaxxECU MTune calibration and datalogging.
---

# MaxxECU MTune Tuning Rules

## 1. Direct XML First — MTune UI Automation Only Where Needed
- **Prefer direct XML editing via `scripts/edit_maxxecu.ps1` for 95% of `.MaxxECU-save` changes** (VE, Lambda, Ignition, Warmup, Cruise PID, Idle scalars/tables, 8HP shifts, GPOs, LoggingV2). Always preserve the `<?xml version="1.0" encoding="utf-16"?>` header, CRLF line endings, UTF-8 **without BOM**, and all existing `DynamicMemoryAddress` attributes.
- **One Subsystem Per Revision & Fast Rollback:** Avoid stacking multiple unproven idle/fan/spark hypotheses into one revision. If a change regresses drivability on the next log, roll back cleanly to the last proven base before iterating.
- **Day-1 New-Build Checklist:** Before tuning any new vehicle, cross-check mechanical gauges against ECU sensors (e.g., fuel pressure) AND verify internal ECU `LoggingV2` captures key safety/idle channels (`563`, `152`, `411`, `524`, fuel pressure, knock) so a laptop disconnect never loses diagnostic data.
- **Reserve `skills/maxxecu-mtune-tuning/scripts/mtune_ui.ps1` (Windows UIA)** strictly for MTune-only operations that XML cannot safely allocate alone:
  - Adding a new **4D axis** or resizing table breakpoints so MTune allocates valid firmware `DynamicMemoryAddress` slots
  - Opening MTune's native **File → Compare File** viewer and capturing DPI-aware verification screenshots
  - Safety-gated offline `Save As` templates (launch offline `MaxxECU.exe` in a daemon `run_command` with `Start-Process ... -Wait`, and remind the user to keep hands off mouse/keyboard during the brief UI pass)

## 2. Hard Calibration & Safety Guardrails
- **NEVER Auto-Flash or Live-Write a Connected ECU:** Never automate connecting to a live ECU, writing calibrations, updating firmware, or running output tests. Always instruct the user to review MTune's **File → Compare File** against the prior revision and flash the vehicle themselves.
- **NEVER Overwrite a Baseline `.MaxxECU-save`:** Never use `Ctrl+S` on a baseline tune. Always write to a clean versioned filename (`<VEHICLE>_MM_DD_V##.MaxxECU-save`, keeping descriptions in the changelog/sheet rather than bloated filenames).
- **Mandatory Post-Edit Verification:** Every generated `.MaxxECU-save` MUST pass both:
  1. `scripts/diff_maxxecu.ps1 -BasePath <parent> -TargetPath <new>` confirming **only** intended settings/tables changed and zero `DynamicMemoryAddress` corruption, AND
  2. `scripts/parse_maxxecu.ps1 -Path <new>` confirming clean XML parse and calibration audit.

## 3. Incoming Datalog & Multi-Vehicle Discipline
- **Native Binary `.maxxlog` Decoding:** Use `scripts/parse_maxxecu.ps1` directly on `.MaxxECU-Zip-log`, `.MaxxECU-log`, `.maxxlog` (including binary LZ4 internal ECU logs), and `.csv` — no manual CSV exports needed.
- **Mandatory Incoming-Tune Diff Check:** On every new log uploaded from a previously tuned vehicle (especially third-party / Sidequests builds), run `scripts/diff_maxxecu.ps1` comparing the log's embedded `.MaxxECU-save` against the last delivered revision. Record any owner/tuner tweaks in the vehicle's changelog; leave subjective comfort edits untouched and only flag mechanical or safety risks.
- **Keep Documentation Synced:** Maintain the unified folder layout (`LOGS/`, `TUNES/`, `ARTIFACTS/`) and keep the vehicle's Google Sheet tuning workbook updated whenever a new verified revision is built.
- **Customer Education, Enablement & Milestone Graphics (`maxxecu-customer-experience`):**
  - Always explain *what* the log proved, *why* it happened physically or in calibration, *what* changed, and *how* the customer verifies it via MTune **File → Compare File** before flashing. Stage all outbound customer emails for explicit user review before sending.
  - **Email #2 Visual Trigger:** On the second customer email (first baseline audit / V1 pass), include an example progress graphic and ask the customer for a clean side-profile or 3/4 photo of their vehicle to use as their custom graphic background.
  - **Per-Update & WOT Social Graphics:** Deliver an updated progress graphic with every tune revision, and once clean WOT pulls are logged, generate both a streamlined Desktop (`1920×1080`) and Mobile FB/IG Story (`1080×1920`) estimated dyno sheet (`render_customer_dyno.ps1`) showing peak HP & TQ from real log data so the customer can share it on social media.
