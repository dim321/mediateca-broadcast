---
title: Hub Broadcast Duration and Playlist Packing - Plan
type: fix
date: 2026-12-24
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# Hub Broadcast Duration and Playlist Packing - Plan

**Target repo:** `mediateca-broadcast`

## Goal Capsule

- **Objective:** Станция получает плейлист, в котором длина слота и стык следующего ролика совпадают с файлом, который реально уходит в эфир.
- **Means:** Хаб меряет delivery-файл в миллисекундах, пакует Playlist по этой длительности и отдаёт точные поля рядом с integer seconds (KTD1, KTD2, KTD3).
- **Authority:** Product Contract этого плана; `CONCEPTS.md` Playlist vs Rotation; v1 package freeze in `AGENTS.md`. Station stall plan ships first: `mediateca-station` `docs/plans/2026-12-24-1446-fix-station-playout-stalls-plan.md`.
- **Stop if:** правка меняет `GET /api/agent/v1/package`, делает Playlist occupancy writer или кладёт probe внутрь `Airtime::ScreenLock`.
- **Execution profile:** migrations and packing tests in Docker with `RAILS_ENV=test`; finish with `bin/ci` in the `web` container.
- **Finish:** implementer ships hub measurement, packing, v2 fields, backfill, and horizon regen.
- **Tail ownership:** hub repo; station parser unit U6 consumes the new fields.

---

## Product Contract

### Summary

Хаб сохраняет длительность эфирного файла точнее целой секунды, пакует дневной Playlist по этой длительности и добавляет миллисекундные поля в v2 package. Старые агенты продолжают читать integer `duration_seconds` и `offset_seconds`. UI и commercial quota остаются на целых секундах.

### Problem Frame

`Media::MetadataExtractor` пишет `format["duration"].to_f.to_i` с исходного файла. После `MediaTranscodeJob` `.ts` уже зондируется, но длительность отбрасывается: `Media::BroadcastFileProbe` хранит только геометрию. Плейлист берёт `rotation_items.display_duration_seconds`, куда заказы копируют усечённый integer исходника. На станции файлы длиннее слота на 0.04–0.80 с. Пока станция доигрывает EOF, календарь съезжает; без точного `offset` следующего клипа стык не вернётся даже после station-first фикса. `Playlists::Fingerprint` не видит длительность медиа, поэтому regen после одной записи duration пропускает persist.

### Requirements

**Measurement**

- R1. Для video packing duration берётся с `broadcast_file` после encode, когда `media_assets.duration_ms` записан; пока поле пустое, packing временно использует integer `duration_seconds`.
- R2. Для audio packing duration берётся с исходного delivery-файла, когда `media_assets.duration_ms` записан; пока поле пустое, packing временно использует integer `duration_seconds`.
- R3. Для image packing duration остаётся `display_duration_seconds`.
- R4. Integer `media_assets.duration_seconds` остаётся полем UI и совместимости; после записи `duration_ms` admin-правка этого integer не становится packing input для video.

**Playlist packing**

- R5. `Playlists::GenerateForDate`, `NeutralPicker` и `NeutralGapFill` шагают packing duration в миллисекундах для timed media.
- R6. Следующий клип в packed stretch получает offset, равный предыдущему packing end в миллисекундах; слот сетки и окно filler не начинаются раньше предыдущего packing end на том же экране.
- R7. Integer `playlist_items.duration_seconds` и `offset_seconds` остаются заполненными для старых агентов, UI и covering SQL.
- R8. Video/audio packing не берёт `display_duration_seconds`, скопированный из усечённого исходника.

**Package and compatibility**

- R9. `GET /api/agent/v2/package` добавляет `duration_ms` и `offset_ms`, когда оба значения записаны; при пустой колонке ключ в JSON не появляется. `duration_seconds` и `offset_seconds` остаются integer.
- R10. `starts_at` в v2 использует packing offset, включая дробную секунду, когда offset не целый; пока миллисекундные колонки пустые, `starts_at` остаётся на integer `offset_seconds`.
- R11. `GET /api/agent/v1/package` не меняется.
- R12. Старый агент, который игнорирует неизвестные JSON-ключи, продолжает разбирать пакет.

**Regen**

- R13. Fingerprint включает packing duration timed media или `PICKER_VERSION` поднимается так, что старые integer playlists пересобираются.
- R14. После записи measured duration текущего library clip хаб ставит `Playlists::EnqueueRegen` на затронутые rotation/station dates.
- R15. Существующие video с геометрией `.ts` и ready audio с исходным файлом получают backfill measured duration; geometry-only `needed?` для video backfill недостаточен.

### Key Decisions

- **Precise duration beside integer seconds.** Старые агенты читают прежние integer поля. (session-settled: user-approved — chosen over replacing integer columns: old fleet must keep decoding v2.) Governs R7, R9, R12.
- **Station stall fix ships first.** Этот план выравнивает календарь после станции. (session-settled: user-approved — chosen over packing-only first: live stalls come from station air/join/poll.) Governs R9.
- **Playlist stays a projection.** Occupancy writers do not gain duration probe or playlist inserts. Governs R14.

### Actors

- A1. Operator / library pipeline — upload, transcode, probe.
- A2. Playlist generator — daily projection.
- A3. Station agent — v2 consumer; new agent reads ms fields, old agent reads integers.

### Key Flows

- F1. New video becomes broadcast-ready
  - **Trigger:** transcode attaches `.ts`.
  - **Actors:** A1, A2
  - **Steps:** probe writes geometry and `duration_ms`; regen rebuilds horizon playlists.
  - **Covered by:** R1, R14
- F2. Generate packs filler into a measured gap
  - **Trigger:** `GenerateForDate` fills an unoccupied stretch.
  - **Actors:** A2
  - **Steps:** longest clip that fits uses millisecond duration; remainder and next offset stay in milliseconds.
  - **Covered by:** R5, R6
- F3. Station fetches v2
  - **Trigger:** agent GET package.
  - **Actors:** A3
  - **Steps:** entries carry integer fields plus ms fields; ETag changes when packing timing changes.
  - **Covered by:** R9, R10, R12

### Acceptance Examples

- AE1. Truncation gone. **Covers R1 / R5.** Given a `.ts` whose ffprobe duration is 10.040 s, when the playlist packs that clip, then packing duration is 10040 ms, not 10 s.
- AE2. Offset abutment. **Covers R6 / R10.** Given two packed clips 10040 ms then 14280 ms from offset 0, then the second `offset_ms` is 10040 and `starts_at` carries the fractional second.
- AE3. Old integer fields. **Covers R7 / R9 / R12.** Given the same items, then `duration_seconds` and `offset_seconds` remain JSON integers.
- AE4. Image slot. **Covers R3.** Given a PNG with `display_duration_seconds=15`, then packing duration stays 15000 ms from display duration.
- AE5. Fingerprint. **Covers R13.** Given a current playlist built on truncated seconds, when measured duration is written and regen runs, then generate persists a new current version.

### Success Criteria

- Covering files on the test station have packing duration within one frame of ffprobe on the cached delivery file.
- After horizon regen, neighboring v2 `starts_at` values abut by packing duration, not by truncated seconds.
- v1 package request body shape is unchanged.

### Scope Boundaries

- In scope: measurement, schema siblings, packing, fingerprint, v2 additive fields, backfill job, regen, contract doc, `Agent::ScreenTimelines` digest inputs that must match v2 timing.
- Out of scope: v1 package, commercial quota formula, cabinet/admin integer labels, APK, station air engine.

#### Deferred to Follow-Up Work

- Station stall fix, if not yet shipped.
- Changing commercial quota or order print snapshots to milliseconds.
- Admin playlist “near now” SQL using millisecond covering.
- Neutral min-seconds comparison policy beyond “compare packing duration to `neutral_min_seconds * 1000`”.

### Dependencies

- Station plan U6 should land before operators rely on new agents following ms packing. Hub may ship fields earlier; old and un-updated agents ignore unknown keys and keep integer covering.
- `Playlists::EnqueueRegen` stays outside FWW transactions.

### Sources

- `app/domain/media/metadata_extractor.rb`, `app/domain/media/broadcast_file_probe.rb`, `app/jobs/media_transcode_job.rb`
- `app/domain/playlists/neutral_picker.rb`, `neutral_gap_fill.rb`, `generate_for_date.rb`, `fingerprint.rb`, `package_from_playlists.rb`
- `docs/solutions/architecture-patterns/playlist-as-airtime-projection.md`
- `docs/solutions/architecture-patterns/playlist-from-advertising-orders.md`
- `specs/002-monitors-broadcast-tz/contracts/agent-api-v2.md`
- Live cache table 2026-12-24: files 0.04–0.80 s longer than integer slots.

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Store measured delivery duration as integer milliseconds on `media_assets`.** Video from `.ts` probe; audio from original file; images leave measured ms null and pack from display seconds. Instantiates R1, R2, R3.
- KTD2. **Add nullable `duration_ms` and `offset_ms` on `playlist_items`; keep NOT NULL integer seconds.** Generate writes both. Regen inserts a new current version rather than updating old rows in place. (session-settled: user-approved — chosen over widening integer columns: old agents decode integer JSON.) Instantiates R6, R7, R9.
- KTD3. **Timed-media packing duration is measured ms, not `display_duration_seconds`.** Display duration remains for images, UI, quota, and order snapshots. Instantiates R4, R8.
- KTD4. **Packing arithmetic, gap fit, merge key, and v2 `starts_at` use millisecond offset.** Integer `offset_seconds` is `offset_ms / 1000` floored for compatibility. Instantiates R5, R6, R10.
- KTD5. **Bump `PICKER_VERSION` to `v3` and include measured duration in fingerprint payloads.** Instantiates R13.
- KTD6. **Backfill selects video with attached `broadcast_file` and missing `duration_ms`, and ready audio with a delivery file and missing `duration_ms`.** Probe jobs persist `duration_ms` even when video geometry is already present, then `EnqueueRegen.from_rotation`. Do not reuse geometry-only `BroadcastFileProbe.needed?` as the backfill gate. Instantiates R14, R15.
- KTD7. **v1 `Agent::PackageBuilder` stays byte-compatible.** Instantiates R11.

### High-Level Technical Design

Duration write-back and packing:

```mermaid
flowchart TB
  upload[source upload] --> meta[MetadataExtractor integer UI duration]
  meta --> encode[TsEncoder broadcast_file]
  encode --> probe[BroadcastFileProbe geometry plus duration_ms]
  probe --> regen[EnqueueRegen]
  regen --> pack[GenerateForDate millisecond packing]
  pack --> v2[PackageFromPlaylists integer plus ms fields]
```

Compatibility split:

```mermaid
flowchart LR
  item[playlist item] --> oldAgent[old agent integer covering]
  item --> newAgent[new agent duration_ms offset_ms]
  item --> ui[admin UI integer labels]
```

### Assumptions

- ffprobe `format.duration` on `.ts` is an adequate packing measure; PTS-span audit is deferred unless packing still disagrees with station ScanFile by more than one frame.
- Flooring integer `offset_seconds` is enough for old agents; they already truncate.
- Horizon regen after backfill may change v2 `starts_at` strings and therefore live covering keys; that matches current regen behavior.

### Sequencing

U1 schema and measurement, U2 packing, U3 fingerprint/regen/backfill, U4 v2 package and contract after U3, U5 docs.

### System-Wide Impact

Playlist is a projection. Duration backfill is a catalog mutation like replace-clip and must regen. Opening slot already waits for day-bound welcome (`prelude_until`); later hour-grid slots currently start at wall-clock `slot_start` even if the previous packed stretch overruns. `insert_all!` skips `PlaylistItem` validations, and `playlist_items.duration_seconds` still has a `> 0` check. Playlist `etag_payload` today hashes integer offset and duration; package ETag hashes the v2 entries JSON. Admin covering SQL still uses integer columns. Play events still match media id and screen, not duration.

### Risks

- Regen during a live day restarts covering keys. Mitigation: ship after station stall fix; regen horizon as today.
- `display_duration_seconds` shorter than the file currently lengthens the slot; after KTD3 the slot follows the file. Operator “show shorter than file” is deferred.
- `insert_all!` skips validations; generate must populate new columns explicitly and keep integer `duration_seconds` at least 1.
- Geometry-complete videos skip today's probe job. Mitigation: U3 persists `duration_ms` even when width and height are already present.
- Current playlists keep serving integer timing until U3 regen writes millisecond columns. U4 omits null ms keys so a mixed package stays parseable.

---

## Implementation Units

### U1. Measure and store delivery duration_ms

- **Goal:** Persist millisecond duration of the file the station plays.
- **Requirements:** R1, R2, R3, R4
- **Dependencies:** none
- **Files:** `db/migrate/*_add_duration_ms_to_media_assets.rb`, `db/schema.rb`, `app/domain/media/metadata_extractor.rb`, `app/domain/media/broadcast_file_probe.rb`, `app/jobs/media_transcode_job.rb`, `app/jobs/process_media_metadata_job.rb`, `app/models/media_asset.rb`, `spec/domain/media/metadata_extractor_spec.rb`, `spec/domain/media/broadcast_file_probe_spec.rb`, `spec/jobs/media_transcode_job_spec.rb`, `spec/jobs/process_media_metadata_job_spec.rb`
- **Approach:** Implements KTD1. Add `media_assets.duration_ms`. Extractor keeps integer `duration_seconds` for UI and also returns millisecond duration from ffprobe without `.to_i` truncation of the packing value. Transcode/`BroadcastFileProbe` writes `duration_ms` from the `.ts`. Audio metadata job writes `duration_ms` from the original file. Images leave `duration_ms` null. Do not run probe inside occupancy locks.
- **Patterns to follow:** `MediaTranscodeJob#persist_ready!` already merges probe metadata; extend that write.
- **Test scenarios:**
  - ffprobe duration `10.040` stores `duration_ms=10040` and integer `duration_seconds=10`.
  - Transcode persist writes `duration_ms` from the local `.ts`, not only width/height.
  - Image asset keeps `duration_ms` nil.
  - Admin update of integer `duration_seconds` does not clear measured `duration_ms`.
- **Verification:** Extractor, probe, and transcode specs pass.

### U2. Pack Playlist items in milliseconds

- **Goal:** Daily projection abutment follows measured file length.
- **Requirements:** R5, R6, R7, R8
- **Dependencies:** U1
- **Files:** `db/migrate/*_add_millisecond_timing_to_playlist_items.rb`, `db/schema.rb`, `app/domain/playlists/generate_for_date.rb`, `app/domain/playlists/neutral_picker.rb`, `app/domain/playlists/neutral_gap_fill.rb`, `app/models/playlist_item.rb`, `spec/domain/playlists/generate_for_date_spec.rb`, `spec/domain/playlists/neutral_picker_spec.rb`, `spec/domain/playlists/neutral_gap_fill_spec.rb`, `spec/support/playlist_generation.rb`
- **Approach:** Implements KTD2, KTD3, KTD4. Picker `duration_for` returns packing ms: image uses display seconds×1000; video/audio uses `media_assets.duration_ms`, falling back to integer seconds×1000 only while `duration_ms` is null. Gap fill compares and subtracts ms. Generator cursor uses ms; `emission` accepts millisecond offsets; merge key uses ms offset. The opening slot already waits for welcome; every later slot and gap window on a screen starts at `max(wall-clock start, previous packed end)` in milliseconds. Write `duration_ms`, `offset_ms`, and floored integer seconds, keeping integer duration at least 1 so the existing check constraint holds. Integer `etag_payload` may stay unchanged when only millisecond fields move; U3 fingerprint `v3` is what forces persist. `neutral_min_seconds` compares packing ms to min×1000.
- **Patterns to follow:** existing integer abutment specs; change expected next offset to previous offset plus packing duration in the new unit.
- **Test scenarios:**
  - Covers AE1. Video with `duration_ms=10040` packs 10040, not 10.
  - Covers AE2. Next item `offset_ms` equals previous `offset_ms + duration_ms`.
  - Covers AE4. PNG packs from `display_duration_seconds`.
  - Gap remainder 15000 ms fits a 10040 ms filler and then a 3960 ms remainder test clip only if it fits.
  - Integer `duration_seconds` on the item equals packing ms / 1000 floored and stays `> 0`.
  - A measured commercial stretch that overruns the next hour-grid slot starts the next item at the packed end, without overlapping covering on the same screen.
- **Verification:** Playlist generation specs pass.

### U3. Fingerprint, backfill, and regen

- **Goal:** Measured duration actually rebuilds current playlists.
- **Requirements:** R13, R14, R15
- **Dependencies:** U1, U2
- **Files:** `app/domain/playlists/fingerprint.rb`, `app/models/media_asset.rb`, `app/jobs/media/broadcast_file_probe_job.rb`, `app/jobs/media/enqueue_missing_broadcast_probes_job.rb`, `app/jobs/media_transcode_job.rb`, `app/jobs/process_media_metadata_job.rb`, `spec/domain/playlists/fingerprint_spec.rb`, `spec/jobs/media/broadcast_file_probe_job_spec.rb`, `spec/jobs/media/enqueue_missing_broadcast_probes_job_spec.rb`, `spec/jobs/media_transcode_job_spec.rb`, `spec/jobs/process_media_metadata_job_spec.rb`, `spec/models/media_asset_spec.rb`
- **Approach:** Implements KTD5, KTD6. Bump `PICKER_VERSION` to `v3`. Include `duration_ms` in rotation item fingerprint payload. Add a missing-duration predicate and enqueue backfill. `Media::BroadcastFileProbeJob` and `MediaTranscodeJob#ensure_ready_with_probe` persist `duration_ms` when a video has `broadcast_file` and `duration_ms` is nil, even if width/height are already present. Ready audio with a delivery file and nil `duration_ms` is re-probed from the original file. After a successful duration write, `EnqueueRegen.from_rotation` for rotations that use the asset, including commercial/neutral, not only service ready. Horizon dispatch then persists because fingerprint changed.
- **Patterns to follow:** `became_ready_service_clip?` regen; do not generate inline.
- **Test scenarios:**
  - Covers AE5. Current playlist fingerprint differs after `duration_ms` write and `PICKER_VERSION` v3; generate inserts a new current version.
  - Video with geometry present and `duration_ms` nil is selected by backfill.
  - Video with geometry and `duration_ms` present is not selected.
  - Audio with attached file and `duration_ms` nil is selected; audio with `duration_ms` present is not.
  - `BroadcastFileProbeJob` writes `duration_ms` for a geometry-complete video instead of returning on `needed?`.
  - Commercial clip duration write enqueues regen for stations using its rotation.
- **Verification:** Fingerprint and job specs pass.

### U4. Additive v2 package fields

- **Goal:** New agents receive millisecond timing; old agents still parse integers.
- **Requirements:** R9, R10, R11, R12
- **Dependencies:** U2, U3
- **Files:** `app/domain/playlists/package_from_playlists.rb`, `app/domain/agent/screen_timelines.rb`, `specs/002-monitors-broadcast-tz/contracts/agent-api-v2.md`, `spec/domain/playlists/package_from_playlists_spec.rb`, `spec/requests/api/agent/v2/packages_spec.rb`, `spec/domain/agent/package_builder_spec.rb` or existing v1 request spec
- **Approach:** Implements KTD4, KTD7. When current items have both `duration_ms` and `offset_ms`, entry payload includes those fields and `starts_at` uses millisecond offset with fractional iso8601 when needed. When either column is null, omit the ms keys and keep `starts_at` on integer `offset_seconds`. Integer fields stay. Screen timeline digest uses the same timing the v2 entry uses. v1 builder untouched.
- **Patterns to follow:** current `entry_payload`; ETag already hashes entries JSON.
- **Test scenarios:**
  - Covers AE3. JSON types of `duration_seconds` and `offset_seconds` are integers.
  - After U3 regen, entry includes `duration_ms` and `offset_ms` matching the playlist item.
  - Current item with null ms columns omits those keys and keeps integer `starts_at`.
  - `starts_at` for `offset_ms=10040` is anchor plus 10.040 s.
  - v1 package spec still expects overlapping-plan JSON without the new keys.
  - ETag changes when `duration_ms` changes.
- **Verification:** Package and request specs pass.

### U5. Contract and operator docs

- **Goal:** Station implementers and operators can read the additive contract.
- **Requirements:** R9, R11
- **Dependencies:** U4
- **Files:** `specs/002-monitors-broadcast-tz/contracts/agent-api-v2.md`, `CONCEPTS.md` only if Playlist timing wording must mention millisecond packing beside `offset_seconds`
- **Approach:** Document additive fields, integer compatibility, and that packing uses delivery-file duration for timed media. Do not change v1 contract.
- **Test expectation:** none -- documentation only; request specs in U4 cover the contract.
- **Verification:** Contract example includes both integer and ms fields.

---

## Verification Contract

- `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/media/metadata_extractor_spec.rb spec/domain/media/broadcast_file_probe_spec.rb spec/jobs/media_transcode_job_spec.rb spec/jobs/process_media_metadata_job_spec.rb spec/jobs/media/broadcast_file_probe_job_spec.rb spec/jobs/media/enqueue_missing_broadcast_probes_job_spec.rb spec/domain/playlists/generate_for_date_spec.rb spec/domain/playlists/neutral_picker_spec.rb spec/domain/playlists/neutral_gap_fill_spec.rb spec/domain/playlists/fingerprint_spec.rb spec/domain/playlists/package_from_playlists_spec.rb spec/requests/api/agent/v2/packages_spec.rb`
- Finish with `docker compose exec -e RAILS_ENV=test web bin/ci` before push; after a PR exists, use PR CI instead of repeating local `bin/ci`.
- After deploy: backfill `duration_ms`, confirm horizon regen, compare cached file ffprobe to v2 `duration_ms`.

## Definition of Done

- R1–R15 hold.
- v1 package specs unchanged in body shape.
- Migrations keep integer columns and check constraints.
- Abandoned packing experiments removed from the diff.
- `CONCEPTS.md` Playlist entry still describes integer `offset_seconds` as the compatibility field if ms columns are added; update the glossary if packing units change in the product vocabulary.

## Appendix

Packing today prefers `display_duration_seconds`, which orders copy from truncated source integers. Probe after encode already has the `.ts` path and currently discards duration. Fingerprint `PICKER_VERSION` is `v2`.
