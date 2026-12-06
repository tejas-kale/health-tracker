# Health Tracker v1 spec

Health Tracker is a personal, single-user native SwiftUI app (iOS and macOS) for running a four-phase progressive metabolic health and habit-tracking **Program** grounded in Dr. Jason Fung & Prof. Tim Spector's principles, paired with calm health metrics, read-only Apple Health integration, and 100% private on-device AI meal logging and weekly coaching.

This spec is the hand-off from the planning map, [Health Tracker v1 Spec](https://github.com/tejas-kale/health-tracker/issues/1). Each section links the ticket that holds the full decision and its reasoning. Terms in **bold** are defined in [GLOSSARY.md](GLOSSARY.md); use them in code and UI.

---

## 1. Scope

**In v1**
- Native SwiftUI app for iPhone and Mac (single user, personal TestFlight distribution for both platforms), reusing `~/Code/centtrail`'s XcodeGen + Swift Package + `pointfreeco/sqlite-data` + CloudKit private DB architecture and `~/Code/tts-playground`'s calm Apple HIG visual polish.
- Four-**Phase** progressive **Program** (7-day calendar-guided cadence, user-controlled advancement, cumulative **Habit** stacking) transitioning into ongoing **Maintenance**.
- Unified photo + free-text **Intake** logging with on-device **MLX Swift** extraction (**MedGemma 2 E4B** on iPhone, **MedGemma 2 26B-A4B** on Mac), async CloudKit enrichment queue, **Saved Dish** auto-learning, and a 3-tap manual offline fallback.
- Read-only iPhone Apple Health ingestion (daily steps, discrete workouts, weight, optional one-time height pre-fill, and iOS 18+ `HKStateOfMind`) synced to Mac via CloudKit, plus manual Waist Circumference and Waist-to-Height Ratio (WHtR).
- Calm visual progress (14-day rolling consistency, 7-day dot strip, quiet **Fasting Window** bar, 7-day rolling **Weight Trend**, Monday–Sunday **Plant Species** meter), read-only archived Sunday **Weekly Review**, and iPhone-only Phase-gated **Nudge**s.
- Clean domain `.sqlite` export on iPhone & Mac (with optional meal-photo `.zip` bundle) and opt-in daily automatic Mac backups.

**Not in v1**
- **Gamification**: XP, badges, levels, or strict streak counters/reset penalties.
- **Calorie or macro counting**: Explicitly excluded; conflicts with Fung & Spector's insulin and whole-food framing.
- **Multi-user or social features**: Strictly personal single-user app.
- **General-purpose health OS**: Sleep tracking, blood work/labs, and arbitrary custom protocols (keep the schema extensible, don't build them in v1).
- **Third-party cloud LLM APIs**: Zero external inference calls; all health data stays on-device and in private iCloud.
- **Audio/voice meal logging**, **daily AI wrap-ups / on-demand coach chat / Today micro-insights**, **12h fast-completion notifications**, **writing back to Apple Health**, **in-app Restore/Import**, and **CSV/JSON/Markdown exporters**.

---

## 2. Prerequisites & Hardware Targets

1. **Paid Apple Developer Program account** — required for CloudKit private DB, TestFlight internal distribution (iOS + macOS, 90-day expiry, zero App Review), and iOS memory entitlements.
2. **Hugging Face access to MedGemma 2** — accept HAI-DEF terms for `google/medgemma-2-E4B-it` and `google/medgemma-2-26B-A4B-it`, and provide an `HF_TOKEN` (stored in Keychain) for authenticated on-demand weight downloads (or point Settings at verified `mlx-community` / private 4-bit MLX conversions). Personal TestFlight use does not trigger third-party HAI-DEF redistribution duties; keep all UI and coaching framed as personal habit tracking, not clinical diagnosis or treatment.
3. **Target hardware**:
   - **iPhone**: 12 GB+ RAM running iOS 18+ (for MedGemma 2 E4B resident memory and `HKStateOfMind`).
   - **Mac**: Apple Silicon with 48 GB unified memory (M5 Pro target for MedGemma 2 26B-A4B MoE).
4. **Repository bootstrap**: Remove the initial unused Python `uv` scaffold (`pyproject.toml`, `.python-version`, `src/health_tracker/`) when initializing the XcodeGen + Swift Package workspace.

---

## 3. Platform, Persistence & Sync Architecture

Sources: [Research iOS + macOS platform trade-offs (SwiftUI vs. Web/PWA)](https://github.com/tejas-kale/health-tracker/issues/2), [Decide platform & cross-device sync architecture](https://github.com/tejas-kale/health-tracker/issues/3).

- **Stack**: Native SwiftUI targeting iOS and macOS, structured with XcodeGen + local Swift Package modules (mirroring `~/Code/centtrail`).
- **Device parity**:
  - **Mac**: Full logging and review parity (text/file meal logging, manual **Body Measurement**s and **Movement**, **Daily Check-In**, richer trends & charts, local 26B-A4B inference and async enrichment draining).
  - **iPhone**: Adds native HealthKit ingestion, camera capture, on-device E4B extraction, and 100% offline local `UNUserNotificationCenter` **Nudge**s.
- **Persistence & sync**: `pointfreeco/sqlite-data` (`SyncEngine` + CloudKit private DB) — real SQL for rolling consistency, 7-day **Weight Trend**, and 20–30 distinct **Plant Species** queries; field-wise last-write-wins sync; inspectable SQLite store; zero servers to run.
  - Follow CloudKit + `sqlite-data` schema rules: UUID primary keys, no non-PK `UNIQUE` constraints, optional/defaulted columns where sync requires them.
- **Distribution**: Unified internal TestFlight channel for both iOS and macOS.

---

## 4. Domain Model & Program Progression

Source: [Define the 4-week program domain model & progression rules](https://github.com/tejas-kale/health-tracker/issues/4). Canonical definitions live in [GLOSSARY.md](GLOSSARY.md).

### Core entities
`Program`, `Phase` (1–4), `Maintenance`, `Habit`, `Intake` (`Meal` | `Snack` | `Beverage`), `Fasting Window`, `Plant Species`, `Fermented Serving`, `Daily Check-In`, `Slip`, `Dietary Profile`, `Saved Dish`, `Body Measurement`, `Weight Trend`, `Movement`, `Weekly Review`, `Nudge`.

### Progression & lifecycle
- **Calendar-guided, user-controlled**: **Phase**s 1–4 follow a 7-day cadence (suggested transitions on Days 1, 8, 15, 22), but advancement is always user-triggered (hold a **Phase** longer or advance early; never auto-advances and never gates on a consistency `%`).
- **Cumulative stacking**: Each new **Phase** adds its **Habit** pillar while keeping prior **Habit**s active.
- **Maintenance (Day 29+)**: Steady-state mode after **Phase** 4 where all four **Habit** pillars remain active indefinitely, supporting optional fresh 4-week resets or temporary focus weeks.
- **Passive extraction, active evaluation**: Logged **Intake** records always store underlying nutrition facts (timestamps, whole-food status, **Plant Species**, **Fermented Serving**) even before later **Phase**s unlock so baselines exist. **Habit**s are only scored — and **Slip** records only generated — for active **Phase**s.

### Source of truth & daily states
- **Hybrid model**: Logged **Intake** events automatically feed active **Habit** signals; an optional **Daily Check-In** confirms or overrides active **Habit**s on days where not every meal is logged.
- **Three daily states**: `On-Target`, `Slip`, and `Unlogged`. `Unlogged` days stay neutral — never auto-passed and never silently penalized.
- **Guilt-free Slips**: Off-plan events record neutrally as a **Slip** (with optional situational context such as travel or social dining) and feed rolling consistency over logged days without resetting progress.

### Per-Phase tracking rules

| Phase | Habit pillar | Tracking & scoring rules |
|---|---|---|
| **Phase 1** | Eliminate liquid sugars, added fructose & artificial sweeteners | Exception-based: water, black coffee, and plain tea are not logged. Sugary drinks, fruit juice, sweetened chai/lassi, or artificially sweetened drinks log a **Slip** (via **Intake** or quick tap); **Daily Check-In** confirms a clean day. |
| **Phase 2** | Zero snacking & 12–14h overnight fast | **Fasting Window** inferred from yesterday's final caloric **Intake** to today's first caloric **Intake** (editable in **Daily Check-In**), attributed to the **day the fast ends** under a **clean-fast rule** (water, black coffee, plain tea do not break the fast). Target: 12h minimum / 14h stretch (capped at 18h with `"Missing dinner?"` backfill cue). Target 2–3 distinct **Meal**s/day; any **Snack** logs a Phase 2 **Slip**. |
| **Phase 3** | Whole foods & natural fats | Per-meal Whole Food vs. Refined Carbs / Ultra-Processed flag (flagged items log a **Slip**; **Daily Check-In** fallback on unlogged days). Strict Fung/Spector defaults (overridable per log): white rice, white poha, sabudana, and maida flag as refined-carb **Slip**s; jowar/bajra/ragi bhakri, brown/hand-pounded rice, and whole dals stay Whole Food. |
| **Phase 4** | Plant diversity & daily fermented food | Monday–Sunday calendar week targeting **20–30 distinct Plant Species** (integer 1 point per canonical species; herbs, spices, nuts, seeds, legumes, whole grains, coffee, and tea included; variants such as baby spinach and spinach deduplicate to one) + **1 daily live, raw, unsweetened Fermented Serving** (dahi, taak, kefir, plain yogurt, sauerkraut, kimchi, miso — cooked batters like idli/dosa/dhokla and sourdough are excluded from **Fermented Serving** but still count toward **Plant Species**). |

---

## 5. AI Meal Logging & Habit Extraction

Source: [Design AI meal logging & habit extraction](https://github.com/tejas-kale/health-tracker/issues/5).

- **Unified composer (no audio)**: Single sheet accepting a plate photo, free-text dish name/description, or both.
- **Dietary Profile**: User-editable culinary context seeded for **egg-free vegetarian, Maharashtrian & Berlin staples**, injected into extraction prompts so dish names and plate photos are interpreted accurately.
- **Capture-to-Review lifecycle**:
  - Run local extraction inline and present compact editable chips + 1-tap confirm.
  - Show a brief 1-line LLM rationale **only** when flagging a **Slip** or when confidence is low.
  - **Phase-aware visibility**: Active-**Phase** signals appear prominently; passively extracted future-**Phase** signals sit inside a collapsed **"More signals"** disclosure (stored and editable if expanded).
  - **Async `"Pending extraction"` escape hatch**: If the user saves immediately (or inference is slow/deferred to Mac), save the **Intake** right away with its capture timestamp so **Fasting Window** updates immediately. When background/Mac enrichment finishes, auto-apply extracted tags with a subtle **"Review"** indicator rather than blocking stats.
- **Structured extraction rules**:
  - **Single Intake per occasion**: Food + drink logged together stays one **Meal** carrying all extracted signals (including `liquidSugar` and tea/coffee **Plant Species**); `Beverage` is for standalone drinks.
  - **Timestamp & kind defaults**: Default timestamp uses photo EXIF (if within 24h) or current time, honoring explicit times in text (e.g. `"lunch at 1pm"`). **Meal** vs. **Snack** is inferred from substance/portion with a 1-tap override in review.
  - **Curated Plant Species list**: Ship a local canonical catalog (~200–300 species + aliases, explicitly covering Indian/Maharashtrian dals, millets, vegetables, herbs & tadka spices alongside Berlin/European staples) that the LLM maps onto, with free-form fallback for unlisted species and easy rename/merge.
  - **Saved Dish memory**: Infer canonical recipe ingredients and spices on first log as removable/addable chips. Auto-create/update a **Saved Dish** whenever the user edits an extracted dish, and pre-fill immediately (skipping the LLM) on exact dish-name repeats unless new text or a photo is attached.
- **3-tap manual fallback**: Structured offline/no-AI sheet — pick `Meal`/`Snack`/`Beverage` + timestamp, toggle active-**Phase** flags (Liquid Sugar / Whole Food / Fermented), optionally pick recent **Saved Dish** or **Plant Species** chips, and save.

---

## 6. On-Device LLM Runtime, Packaging & Async Enrichment

Sources: [Research on-device MedGemma 2 runtimes for iOS & macOS](https://github.com/tejas-kale/health-tracker/issues/8), [Decide on-device LLM runtime, model packaging & async enrichment architecture](https://github.com/tejas-kale/health-tracker/issues/9).

### Runtime & packaging
- **Unified runtime**: **MLX Swift** (`mlx-swift-lm` + `MLXVLM` + `MLXGuidedGeneration`/`@Generable`) on both iPhone and Mac, isolated behind a small `HealthInferenceEngine` Swift protocol so runtime swaps never touch SwiftUI views or persistence.
- **Models & quantization**:
  - **iPhone (12 GB+ RAM)**: 4-bit MLX **MedGemma 2 E4B** (~4.5 GB on disk; ~5.5–6.5 GB peak resident RAM with vision projector + KV cache).
  - **Mac (48 GB unified memory)**: 4-bit MLX **MedGemma 2 26B-A4B MoE** (~15 GB on disk; ~58–63 tok/s decode class).
  - Hugging Face repo IDs are configurable in Settings so ports or private conversions can be swapped without rebuilding.
- **Download & storage**: Authenticated on-demand download via `swift-huggingface` using `HF_TOKEN` from Keychain, stored in `Library/Application Support/` with `URLResourceValues.isExcludedFromBackup = true` (never `Library/Caches/`).
- **iOS entitlements & lifecycle**:
  - Mandatory entitlements: `com.apple.developer.kernel.increased-memory-limit` and `com.apple.developer.kernel.extended-virtual-addressing`.
  - Cap context at **4K–8K tokens** on iOS.
  - Lazy-load on demand. On iPhone, unload weights immediately on `scenePhase == .background`, memory warning, or ~2 min idle; auto-defer to `"Pending extraction"` when `ProcessInfo.thermalState >= .serious` or Low Power Mode is active.
  - On Mac, keep 26B-A4B warm for ~10–15 min idle before unloading.

### Structured output contracts
- **Intake extraction**: Gemma 4 thinking mode **OFF** (`enable_thinking: false`), strict `@Generable` JSON schema:
  - `dishName`, `intakeKind`, `timestampHint`, `liquidSugar`, `wholeFood`, `fermentedServing`, `canonicalPlantSpecies[]`, `unlistedPlants[]`, `confidence`, `shortRationale` (populated only on **Slip** or low confidence).
  - Seeded with the user's **Dietary Profile** and curated canonical **Plant Species** list.
  - On schema/inference failure or timeout, fall back cleanly to `"Pending extraction"` or the 3-tap manual sheet.
- **Weekly Review generation**: Gemma 4 thinking mode **ON** on Mac 26B-A4B and **OFF** on iPhone E4B, producing `@Generable` structured sections:
  - `headline`, `highlights[]`, `slipReflection`, `nextWeekFocus`, `phaseReadinessNote` — rendered in native SwiftUI sections.

### Async CloudKit enrichment queue & photos
- **Device division**: iPhone E4B inline extraction is **final**. Mac 26B-A4B processes only deferred `"Pending extraction"` records (immediate save, thermal/Low-Power defer, model not yet downloaded, or E4B failure) and explicit `"Re-analyze on Mac"` requests.
- **Photos**: Downscale to ~1024px JPEG (~150–300 KB), sync via CloudKit `CKAsset`, and retain across devices for Mac enrichment and visual meal history.
- **State machine & conflict rules**:
  - Track `enrichmentStatus` (`none`, `pending`, `running`, `needsReview`, `confirmed`, `failed`) plus `userEditedAt`.
  - Mac drains `pending` records on launch, foreground, or CloudKit silent push.
  - **User edits always win**: if `userEditedAt` advanced after the record was queued, Mac discards its enrichment write so manual edits are never clobbered.
  - Failed items retry up to **2×** before surfacing a quiet `"Retry / Edit manually"` badge.

---

## 7. Health Metrics & Apple Health Integration

Sources: [Design health metrics & Apple Health integration](https://github.com/tejas-kale/health-tracker/issues/6), [Prototype iPhone & Mac UI/UX flows and visual polish](https://github.com/tejas-kale/health-tracker/issues/10).

### Metrics tracked in v1
- **Body Measurement**:
  - **Weight**: Logged at any frequency (manual or HealthKit). Presented primarily as a **7-day rolling Weight Trend** line with individual raw points dimmed in the background and **no daily delta badges**.
  - **Waist Circumference**: Manual entry on a soft weekly cadence, paired with static user height (stored in Settings, optionally pre-filled once from HealthKit) to compute **Waist-to-Height Ratio (WHtR)** with a `0.50` visceral-fat reference threshold.
  - **Units**: Metric (`kg`, `cm`) by default with a configurable unit preference.
- **Movement**: Companion activity metric tracked outside the four **Habit** pillars (never produces a **Slip**). Combines daily step totals, discrete workouts (walking, resistance training, cycling, etc.), and manual entries against soft configurable **daily step** and **weekly workout** targets.
- **Apple Health State of Mind (`HKStateOfMind`, iOS 18+)**: Twice-daily State of Mind logs (valence, labels, associations, timestamps) synced read-only from Apple Health on iPhone → CloudKit → Mac, displayed read-only in Today and referenced by the Sunday **Weekly Review**. **Never logged or edited in-app** (replaces manual Energy logging).
- **Daily Check-In**: Purely optional sheet for confirming/overriding active **Habit**s on unlogged days, optional **Cravings** (`Calm` / `Noticeable` / `Strong`), and an optional brief reflection note (readable by the **Weekly Review**).

### Read-only HealthKit bridge (iPhone → SQLite/CloudKit → Mac)
- **Read-only**: Reads `HKStatisticsCollectionQuery` (daily steps), `HKWorkout`, `bodyMass`, optional one-time `height`, and `HKStateOfMind` on iPhone and writes them into the shared SQLite/CloudKit store. Never writes to Apple Health.
- **Sync triggers & backfill**:
  - `HKAnchoredObjectQuery` on foreground + manual pull-to-refresh + throttled `HKObserverQuery` background delivery (gracefully handling `errorDatabaseInaccessible` while the iPhone is locked).
  - **30-day initial backfill** on first authorization.
  - Re-queries step totals for **today and yesterday** on each foreground sync so late-night / Apple Watch updates settle accurately.
- **Deduplication & conflict resolution**:
  - Deduplicate all HealthKit imports by `hkUUID`, tagging every record by source (`healthkit` vs. `manual`).
  - **Weight**: If both manual and HealthKit entries exist on the same calendar day, prefer **manual** as the canonical daily value; if multiple HealthKit readings exist on the same day, prefer the **earliest (morning) reading**.
  - **Workouts**: If a manual movement entry overlaps within **±30 minutes** of a HealthKit workout, prefer the **HealthKit workout metrics** (duration/distance/type) while preserving any user note from the manual entry.

---

## 8. Motivation, Weekly Review & Nudges

Source: [Design motivation, AI coach & nudge system](https://github.com/tejas-kale/health-tracker/issues/7).

### Calm visual progress
- **Rolling consistency**: Primary adherence indicator is a **rolling 14-day consistency rate** (`%` of logged days `On-Target`, excluding `Unlogged` days) paired with a calm **7-day dot strip** (`On-Target`, muted `Slip`, hollow `Unlogged`). No streak counter.
- **Fasting Window (Phase 2+)**: Quiet live indicator (`"Fasting · 11h 20m"`) derived automatically from the last logged **Intake** (no manual Start/Stop buttons), showing a subtle **12–14h target band** until the next morning **Intake** is logged. Capped at **18h** with a subtle `"Missing dinner?"` tap-to-backfill cue.
- **Plant Species diversity meter (Phase 4+)**: Monday–Sunday progress bar with a highlighted **20–30 target band**, logged canonical species chips, and quiet zero-LLM `"Not yet this week"` suggestions drawn from **Saved Dish**es and recent weeks.
- **Phase readiness cue**: Neutral inline prompt inside the **Weekly Review** and progress view once ≥7 days have elapsed in the current **Phase**, offering `"Advance to Phase N+1"` or `"Hold another week"`.

### AI Coach (`Weekly Review`)
- **Sole v1 touchpoint**: Read-only Sunday synthesis of the completed Monday–Sunday week (active **Habit**s, **Slip** context, **Plant Species**, **Movement**, **Weight Trend**, read-only `HKStateOfMind`, and **Phase** readiness), archived by week for look-back.
- **Voice & grounding**: Warm reflective companion — celebrates small wins and ties observations and gentle next-week focus directly to Dr. Jason Fung & Prof. Tim Spector principles.
- **Generation**: On-demand when opened on whichever device the user is on (**Mac MedGemma 2 26B-A4B** preferred; **iPhone MedGemma 2 E4B** works offline with a `"Regenerate on Mac"` action).

### Timely `Nudge`s (iPhone-only)
- Delivered locally via `UNUserNotificationCenter` on iPhone only (zero duplicate desktop pings), strictly **Phase-gated**, and **auto-suppressed** when the target action is already logged.
- **v1 trigger catalog**:
  1. **Evening Daily Check-In** — all Phases, default 8:30 PM (suppressed if checked in).
  2. **Dinner cutoff (`"Kitchen closed"`)** — Phase 2+, default 6:45 PM (suppressed if dinner logged).
  3. **Mid-week Plant Species** — Phase 4+, Thu afternoon (suppressed if ≥15 species logged).
  4. **Weekly Waist Circumference & Weekly Review** — all Phases, Sun morning/evening (suppressed if done).
- **Quiet hours, snooze & adaptation**: Configurable quiet hours (default **9:30 PM–7:30 AM**), actionable notifications (`"Snooze 1h"`, `"Log now"`), and **auto-mute after 3 consecutive ignores** until manually re-enabled in Settings.

---

## 9. UI & Interaction Design

Source: [Prototype iPhone & Mac UI/UX flows and visual polish](https://github.com/tejas-kale/health-tracker/issues/10). Approved prototype: **Variant A — Quiet Journal** (`prototype/ui-flows`, commit `ee10b3c`, `prototype_ui.html`).

- **Visual language**: Calm Apple HIG light/dark tokens inspired by `~/Code/tts-playground` — generous whitespace, typographic hierarchy, muted status accents, zero noisy badges.
- **iPhone navigation (3 tabs + floating `+ Log`)**:
  - **Today**: Calm vertical stream — **Phase** + day header, 14-day rolling consistency + 7-day dot strip + quiet **Fasting Window** bar, chronological **Intake** timeline with neutral **Slip** tags and subtle `Pending extraction` / `Review · Confirm` chips, and a quiet footer card for read-only Apple Health **State of Mind** and companion **Movement**.
  - **Trends**: 7-day rolling **Weight Trend** (dimmed raw points), WHtR (`0.50` threshold), companion **Movement**, and Mon–Sun **Plant Species** meter (`20–30`) with zero-LLM *"Not yet this week"* suggestions.
  - **Review**: Read-only archived Sunday **Weekly Review** with `"Regenerate on Mac"`.
- **Mac navigation (2-column `NavigationSplitView`)**:
  - Left sidebar: `Today`, `Body & Trends`, `Plant Species`, `Weekly Reviews`, plus subtle local `Mac 26B MoE` / CloudKit sync status.
  - Right detail: Spacious centered reading canvas (`max-width ~660px`).
- **Progressive 2-step Log Intake sheet**:
  - **Step 1 — Capture**: Minimal sheet with dish text input (`"What did you have?"`), inline camera button for plate photos, up to 3 subtle recent **Saved Dish** pills *only while the input is empty* (tapping one skips the LLM and jumps straight to Review), and a single footer (`Manual` and `Save for Mac` quiet links on the left; `Continue` primary button on the right). No Dietary Profile banner or premature review chrome.
  - **Step 2 — Review before Save**: Dish title, editable timestamp, compact editable active-**Phase** chips, collapsed **"More signals"** disclosure for passively extracted future-**Phase** signals, 1-line rationale + optional neutral **Slip** context *only when a **Slip** is flagged*, and a single **Save Intake** button.
  - **3-Tap Manual Fallback**: Reached via `Manual` for offline / zero-AI logging.

---

## 10. Backup & Data Export

Source: [Decide SQLite backup & personal data export ergonomics](https://github.com/tejas-kale/health-tracker/issues/11).

- **Export-only in v1**: No in-app Restore or Import UI. CloudKit private DB handles cross-device sync and reinstall recovery; clean `.sqlite` snapshots provide a durable, DuckDB/Python/SQLite-queryable escape hatch.
- **Clean domain `.sqlite` snapshot**: Generated off the main actor via `VACUUM INTO` a temporary SQLite file → drop internal `sqlitedata_icloud_*` sync metadata tables → `VACUUM` → atomic move/save.
- **Automatic local backups (Mac only)**:
  - Opt-in user-chosen folder in `Settings → Data & Backup` via `NSOpenPanel`, persisted with a macOS App Sandbox security-scoped bookmark.
  - Runs silently on Mac launch/foreground at most once per calendar day when the DB has changed since the previous backup.
  - Writes DB-only files named `health-tracker-YYYY-MM-DD.sqlite` (meal photos excluded), retaining the **last 14 snapshots** and auto-pruning older matching files.
  - Settings shows folder path, last backup timestamp, a **Back Up Now** button, and a non-intrusive warning if the bookmark becomes stale or unwritable.
- **Manual on-demand export (iPhone & Mac)**:
  - Entry points: `Settings → Data & Backup` (iPhone & Mac) plus `File → Export…` (Mac menu bar).
  - Delivery: iOS Share Sheet on iPhone; Save panel (`.fileExporter` / `NSSavePanel`) on Mac.
  - Default output: `health-tracker-YYYY-MM-DD.sqlite`.
  - Optional **Include meal photos** toggle (off by default) produces `health-tracker-YYYY-MM-DD.zip` containing `health-tracker.sqlite`, locally available `photos/<photo-id>.jpg`, and `manifest.json` (export timestamp, schema version, exported photo count, `missingPhotoIds`). Missing `CKAsset` photos never fail export; they are logged in `manifest.json` with a non-blocking notice.

---

## 11. Settings

| Setting | Scope | Default |
|---|---|---|
| Current **Phase** / **Maintenance** & start date | Synced (SQLite/CloudKit) | Phase 1, start today |
| **Dietary Profile** text | Synced | Egg-free vegetarian, Maharashtrian & Berlin staples |
| Units (`kg`/`cm` vs. imperial) | Synced | Metric (`kg`, `cm`) |
| Static height (for WHtR) | Synced | Pre-filled once from HealthKit if available |
| Soft **Movement** targets (daily steps, weekly workouts) | Synced | User-configurable (e.g. 8,000 steps / 3 workouts) |
| **Nudge** toggles, times & quiet hours (iPhone) | Local (iPhone) | Check-In 8:30 PM, Dinner 6:45 PM, Thu Plants, Sun Waist/Review; quiet 9:30 PM–7:30 AM |
| MLX model Hugging Face repo IDs (E4B / 26B-A4B) | Local per device | Verified 4-bit MLX defaults |
| Hugging Face token (`HF_TOKEN`) | Local Keychain | Prompted on first model download |
| Automatic Mac backup folder & toggle | Local (Mac bookmark) | Off until user chooses folder |

---

## 12. Left to the Build

These details were intentionally left to implementation; keep them plain, conventional, and aligned with `~/Code/centtrail`:

1. **Concrete SQLite schema & migrations** — exact column names, indexes, and `sqlite-data` `@Table` models satisfying the domain entities, `hkUUID` deduplication, `enrichmentStatus` / `userEditedAt` conflict rules, and CloudKit constraints.
2. **XcodeGen `project.yml` & Swift Package layout** — shared core/UI packages plus thin iOS and macOS app targets with required HealthKit, CloudKit, and iOS memory entitlements.
3. **Curated `Plant Species` seed JSON** — the initial ~200–300 canonical species + alias table (including Maharashtrian/Indian and Berlin/European staples) bundled as a read-only resource with user additions stored in SQLite.
4. **Prompt wording & on-device iPhone E4B latency benchmark** — measure real token/s and time-to-first-token on target iPhone hardware to tune the inline-extraction timeout before offering `"Save for Mac"`.
5. **First-run onboarding** — lightweight setup for HealthKit authorization (iPhone), height/unit confirmation, **Dietary Profile** review, and on-demand model download status.

---

## 13. Planning Record

- **Map**: [Health Tracker v1 Spec](https://github.com/tejas-kale/health-tracker/issues/1)
- **Domain glossary**: [GLOSSARY.md](GLOSSARY.md)
- **Research branches**:
  - `research/platform-tradeoffs` (`docs/research/platform-tradeoffs.md`)
  - `research/medgemma-2-runtimes` (`docs/research/medgemma-2-runtimes.md`)
- **Prototype branch**:
  - `prototype/ui-flows` (`prototype_ui.html`, commit `ee10b3c` — Variant A: Quiet Journal)
