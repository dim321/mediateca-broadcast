---
title: Compact Station Package v3 - Plan
type: feat
date: 2026-12-24
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# Compact Station Package v3 - Plan

**Target repos:** `mediateca-broadcast` (contract and hub) and `mediateca-station` (fetch, disk, cache). Canonical contract lives in the hub plan. Station units also appear in `mediateca-station` `docs/plans/2026-12-24-2252-feat-station-fetch-package-v3-plan.md`.

## Goal Capsule

- **Objective:** Станция на медленном канале получает суточный эфирный пакет, который доходит целиком и не останавливает эфир при смене формата.
- **Means:** Хаб отдаёт компактный `GET /api/agent/v3/package`, станция после обновления бинарника переходит на v3, `GET /api/agent/v2/package` остаётся прежним (KTD1, KTD2, KTD3).
- **Authority:** Product Contract этого плана; `CONCEPTS.md` Playlist vs Rotation; v1 freeze in `AGENTS.md`; v2 contract `specs/002-monitors-broadcast-tz/contracts/agent-api-v2.md`.
- **Stop if:** правка меняет тело или ETag `GET /api/agent/v2/package`, меняет `GET /api/agent/v1/package`, делает Playlist occupancy writer или генерирует плейлист inline в package GET.
- **Execution profile:** hub specs in Docker with `RAILS_ENV=test`, then `bin/ci` in the `web` container; station `go test -race ./...`. Hub v3 ships and is live before the station binary switches URL.
- **Finish:** hub serves frozen v3 beside unchanged v2; updated stations fetch v3, keep a v2 disk snapshot until the first successful v3 promote, and fail closed on a v3 body they cannot map.
- **Tail ownership:** hub units U1–U3; station units U4–U6. Station work starts only after hub v3 is live.

---

## Product Contract

### Summary

Хаб добавляет `GET /api/agent/v3/package`: каталог медиа один раз, таймлайн без вложенного `media`, и обрезка уже закончившихся позиций. `GET /api/agent/v2/package` и `GET /api/agent/v1/package` не меняются, чтобы станции до обновления бинарника продолжали старый флоу. Обновлённая станция читает v3, держит снимок v2 на диске до первого успешного promote v3 и отвергает тело, которое нельзя сопоставить.

### Problem Frame

v2 повторяет `media {id, url, mime_type}` на каждой позиции. Presigned URL на `mediamodus` около 470 байт, горизонт станции даёт тысячи позиций, несжатый JSON вырастает до мегабайт. На канале ~8 KiB/s такой GET не укладывается в Thruster `HTTP_WRITE_TIMEOUT` и station `PackageTimeout`. Gzip сильно сжимает повторяющиеся URL, но таймлайн всё равно несёт тысячи позиций, а несжатое тело остаётся тем, что станция декодирует. Уже прошедшие позиции ещё и раздувают кэш-набор.

### Requirements

**Compatibility**

- R1. `GET /api/agent/v2/package` сохраняет текущие ключи, вложенный `media`, `screen_map`, правило ETag по полному `entries` JSON и 304.
- R2. `GET /api/agent/v1/package` не меняется.
- R3. Play events остаются `POST /api/agent/v1/play_events`. `media_asset_id` — id медиа из каталога, тот же `media_assets.id`, что в v2.
- R4. Станция, которая ещё не обновлена, продолжает вызывать только v2 и играет по старому флоу после деплоя хаба с v3.

**v3 contract**

- R5. Новый пакет отдаётся только по `GET /api/agent/v3/package`. URL и есть версия. В теле нет `schema_version`.
- R6. HTTP v3 совпадает с v2: Bearer, `401` `{ "error": "unauthorized" }`, header `ETag`, `If-None-Match` → `304` без тела, `Cache-Control: private, must-revalidate`, никогда `204`, gzip на стороне Thruster.
- R7. Конверт v3: `version`, `etag`, `generated_at`, `valid_until`, `catalog`, `entries`. Ключа `screen_map` нет. `version` и `etag` равны checksum из KTD4. `generated_at` и `valid_until` в checksum не входят. `valid_until` = `now + station.offline_cache_hours`.
- R8. `catalog` — массив `{id, url, mime_type}`, уникальный по `id`, отсортированный по `id`. `url` строится тем же `Agent::BroadcastMediaUrl`, что v2. Presigned query остаётся.
- R9. Позиция в `entries` несёт `for_date`, `broadcast_day_starts_at`, `position`, `offset_seconds`, `starts_at`, `duration_seconds`, `source_kind`, `media_plan_id`, `screen_ids`, `media_id`. Ключи `duration_ms` и `offset_ms` появляются только при `millisecond_timing?`. Вложенного `media` нет.
- R10. Набор включаемых позиций до обрезки тот же, что у v2: текущие плейлисты горизонта `EnqueueRegen.horizon_dates`, порядок `for_date` затем `position`. Позиция без `broadcast_delivery_attachment` опускается. Будущие сутки горизонта остаются. `position` остаётся номером плейлиста.
- R11. После обрезки в теле остаются позиции с концом строго позже `now` запроса. Конец считается правилом KTD5. Позиция с `starts_at` в будущем остаётся. Уже начавшаяся и ещё не закончившаяся позиция остаётся.
- R12. Каталог 200 содержит ровно уникальные `media_id` оставшихся позиций. Пустой горизонт и закрытый день дают HTTP 200, `"catalog": []`, `"entries": []`. Промах горизонта ставит `Playlists::EnqueueRegen` и не генерирует inline. Тело v1 или v2 не подставляется.
- R13. Хаб не отдаёт оставшуюся позицию, чей `media_id` отсутствует в каталоге или у каталожной строки нет `url` или `mime_type`. Станция отвергает такое тело и не делает promote.

**ETag and clip**

- R14. ETag v3 хеширует необрезанную компактную проекцию горизонта: каталог всех включаемых позиций и сами эти позиции, без `generated_at` / `valid_until`. Обрезка по часам checksum не двигает.
- R15. 304 значит, что эта проекция не изменилась. Станция оставляет последний сохранённый список и считает covering локально. Сдвиг окна обрезки сам по себе не даёт 200.
- R16. Смена presigned query в каталоге двигает ETag и даёт 200. Смена тайминга, экранов, медиа или `source_kind` тоже двигает ETag.

**Station**

- R17. Обновлённый бинарник запрашивает только v3. Запасного запроса v2 нет.
- R18. Станция склеивает каталог с таймлайном в runtime-поля, которые уже читают schedule, cache и play events: id, url, mime на позиции.
- R19. Want-set кэша — id из каталога 200, включая id позиций, которые schedule потом отбросит как `ignored_entry`. Prune после promote оставляет только этот набор нового current.
- R20. До первого успешного promote v3 станция играет загруженный снимок v2 с диска, включая `package.pending.json` v2. Офлайн-рестарт после обновления бинарника сохраняет этот эфир.
- R21. Станция не принимает 200 без массива `catalog`. Позиция с пустыми joined `id`/`url`/`mime` не пишется в pending и не promote. Успешный join `catalog: []` и `entries: []` остаётся валидным пустым пакетом.
- R22. Пока на диске или в памяти ещё нет успешно принятого v3, станция не шлёт сохранённый v2 `If-None-Match` на v3. 304 принимается только если текущий или pending пакет уже v3.
- R23. Ошибка v3 GET, включая 404, 5xx и timeout, оставляет последний загруженный пакет и продолжает команды, play events и докачку. Первый старт без диска остаётся без эфира, пока нет 200 v3. `401` по-прежнему ставит reporting на паузу.
- R24. Covering остаётся локальным по сохранённому пакету. Обрезка хаба не заменяет covering на станции.

### Key Decisions

- **Separate v3 URL.** Новый формат живёт на своём пути, как v2 жил рядом с v1. (session-settled: user-directed — chosen over changing v2 in place or content negotiation: old stations keep the hardcoded v2 URL.) Governs R4, R5, R17.
- **v2 stays unchanged.** Станции до обновления бинарника работают по старому флоу. (session-settled: user-directed — chosen over a breaking v2 rewrite: fleet updates after the hub.) Governs R1, R4.
- **Clip finished v3 positions only.** Законченная позиция уходит из тела v3. Начавшаяся и ещё не закончившаяся остаётся. (session-settled: user-directed — chosen over clipping v2 or dropping the covering row: covering and late-start still need that row.) Governs R11, R24.
- **Catalog media once, keep presigned URLs.** (session-settled: user-approved — chosen over per-entry media objects and token download URLs: size comes from repeated URLs, download auth stays presigned.) Governs R8, R9.
- **Hub v3 before station switch.** Обновлённый бинарник не выкатывается на флот, пока v3 не отвечает. Governs R17, R23.

### Actors

- A1. Unupdated station — v2 client, nested `media`.
- A2. Updated station — v3 client, catalog join, v2 disk until first v3 promote.
- A3. Hub — serves v1, v2, and v3; operator admin preview.
- A4. Operator — deploys hub, then station binary.

### Key Flows

- F1. Hub deploy, old binary
  - **Trigger:** v3 live, station still on v2 binary.
  - **Result:** v2 poll unchanged. Covers R1, R4.
- F2. Station upgrade, v2 disk, then first v3 200
  - **Trigger:** new binary boots with `package.json` v2.
  - **Result:** v2 stays on air until v3 cache is ready and promote succeeds. Covers R20, R22.
- F3. v3 poll 200 then 304
  - **Trigger:** compact horizon unchanged, clips end.
  - **Result:** 304, stored list kept, covering local. Covers R14, R15, R24.
- F4. v3 404 or timeout
  - **Trigger:** hub without v3, or slow path.
  - **Result:** last loadable package stays; empty disk stays dark. Covers R17, R23.

### Acceptance Examples

- AE1. Covers R1, R4. After hub ships v3, `GET /api/agent/v2/package` still returns nested `media` and the same ETag as before the v3 builder ran on the same playlists.
- AE2. Covers R11. At 18:00 UTC a 10s clip that started at 17:59:55 remains in the v3 body. A clip that ended at 17:59:59 is absent.
- AE3. Covers R14, R15. Two v3 GETs one minute apart, same playlists, same signing bucket, one clip ended between them: same ETag, second request with `If-None-Match` gets 304.
- AE4. Covers R20, R21. New binary, `package.json` is v2, network down: screens keep playing. Unmarshal of compact v3 into the v2 `Package` struct yields non-empty `entries` with empty `Media`. That body must not promote and must not prune.
- AE5. Covers R12, R13. Missing tomorrow playlist: 200 with today's remaining rows, generate enqueued. Catalog hole: station rejects, previous package stays on air.

### Success Criteria

- Обновлённая станция на том же горизонте скачивает v3, в котором каталог короче суммы повторов v2 `media.url`.
- Старая станция после деплоя хаба не меняет URL, тело и 304.
- После обновления бинарника эфир не гаснет из-за пустого decode или prune, пока первый v3 promote не прошёл.

### Scope Boundaries

**Deferred to Follow-Up Work**

- Снятие v2 и перевод admin preview полностью на v3 как единственный agent body.
- Пакеты по суткам, delta sync, бинарный формат, token download URL вместо presign.
- Измерение прод-размера пакета на живом горизонте `mediamodus`.

**Outside this product's identity**

- Менять occupancy writers или делать Playlist вторым writer.
- Менять `GET /api/agent/v1/package`.
- Генерировать плейлист внутри package GET.

### Dependencies

- Hub v3 must be reachable before a station binary that calls only v3 is rolled to that station.
- Signing bucket and `BroadcastMediaUrl` stay the v2 media URL path.

### Assumptions

- Часы станции и хаба могут расходиться на секунды. Grace window на обрезке нет. Covering на станции локальный, пока последний сохранённый список ещё содержит клип.
- Откат бинарника на v2-only безопасен, пока `package.source` ещё нет. После первого v3 promote диск хранит склеенные `entries` с вложенным `media`, поэтому старый unmarshal может прочитать список. Этот откат вне плана и не проверяется.
- Admin preview в этом плане показывает v3 рядом с v2. Станция `screen_map` не читает.

### Sources

- `app/domain/playlists/package_from_playlists.rb`, `app/controllers/api/agent/v2/packages_controller.rb`, `specs/002-monitors-broadcast-tz/contracts/agent-api-v2.md`
- `mediateca-station` `internal/hub/client.go`, `internal/agent/agent.go`, `internal/schedule/timeline.go`
- `docs/solutions/architecture-patterns/playlist-as-airtime-projection.md`

---

## Planning Contract

### Key Technical Decisions

- KTD1. **New builder, v2 builder untouched.** v3 живёт в `Playlists::PackageV3FromPlaylists`. `Playlists::PackageFromPlaylists` не меняет ключи, ETag и включение. (session-settled: user-directed — chosen over editing the v2 builder: R1.)
- KTD2. **Catalog array plus `media_id`.** Каталог — массив, не map: JSON object key order не должен стать частью контракта. Станция join по `id`. (implements R8, R9.)
- KTD3. **Persist joined runtime package.** После успешного decode v3 станция пишет на диск уже склеенные `entries` с вложенным `media`, плюс маркер `package.source` = `v3`. Старый бинарник этот joined диск не цель отката. `loadDisk` для v2 снимка идёт прежним unmarshal. (implements R18, R20, R21.)
- KTD4. **ETag hashes the unclipped compact projection.** Checksum — SHA-256 of JSON `{catalog, entries}` необрезанного горизонта, каталог уникальных id этих позиций. Тело 200 — обрезанный `entries` и каталог оставшихся id. 304 при том же checksum. (implements R14, R15, R16.)
- KTD5. **Clip duration matches station parse.** Конец = `starts_at + duration`. Duration = `duration_ms` миллисекунд, когда `millisecond_timing?` и `duration_ms > 0`; иначе `duration_seconds` секунд. `starts_at` nil — позиция не входит в обрезанное тело. Часы — `now` билдера, по умолчанию `Time.current`. Grace нет. (implements R11.)
- KTD6. **Fail closed on v3 map.** Hub не эмитит дыру каталога. Станция отвергает 200, если у любой позиции нет строки каталога с непустыми `url` и `mime_type`. Неполный join не пишется в pending и не promote. (implements R13.)
- KTD7. **Clear If-None-Match until first v3 accept.** Пока маркер v3 нет, `fetchETag` для package GET пустой. 304 без маркера v3 игнорируется как ошибка fetch, пакет v2 остаётся. (implements R22.)
- KTD8. **Admin shows both bodies.** `Admin::StationsController#show` оставляет v2 preview и добавляет v3 preview. Flowbite only. (implements operator check during mixed fleet.)

### High-Level Technical Design

Направление, не сигнатуры.

```mermaid
flowchart LR
  oldStation[Old station] -->|GET v2| hubV2[PackageFromPlaylists]
  newStation[Updated station] -->|GET v3| hubV3[PackageV3FromPlaylists]
  hubV2 --> playlists[Current horizon playlists]
  hubV3 --> playlists
  hubV3 --> clip[Clip finished positions]
  newStation --> join[Join catalog to runtime entries]
  join --> cache[Want-set from catalog ids]
  join --> covering[Local covering]
```

```mermaid
sequenceDiagram
  participant S as Updated station
  participant H as Hub
  S->>S: load v2 package.json
  S->>H: GET v3 without v2 If-None-Match
  H-->>S: 200 clipped catalog plus entries
  S->>S: join and download missing media
  Note over S: v2 stays on air
  S->>S: promote v3 and write package.source v3
  S->>H: GET v3 with v3 ETag
  H-->>S: 304
```

```mermaid
stateDiagram-v2
  [*] --> NoPackage
  [*] --> V2OnAir: disk v2
  NoPackage --> V3Pending: v3 200 cache incomplete
  V2OnAir --> V3Pending: v3 200 cache incomplete
  V3Pending --> V3OnAir: catalog media Available
  V2OnAir --> V2OnAir: v3 error or 304 ignored
  V3OnAir --> V3OnAir: 304 or fetch error
  V3OnAir --> V3Pending: v3 200 new ETag cache incomplete
```

Clip keeps a row when `now < starts_at + duration`. Covering on the station stays `[StartsAt, StartsAt+Duration)`.

### Sequencing

1. U1 then U2 on hub. U3 can follow U2.
2. Deploy hub. Confirm v2 still 200/304 for an unupdated station.
3. U4 then U5 then U6 on station. Roll station binary only after v3 is live.

### Implementation Constraints

- Hub tests: Docker `web`, `RAILS_ENV=test`. Finish with `bin/ci` in that container.
- Station tests: `go test -race ./...`.
- Admin stays Flowbite. Cabinet daisyUI is untouched.
- Do not take `Airtime::ScreenLock` or run `GenerateForDate` inside the v3 GET.

---

## Implementation Units

### U1. Hub v3 builder

- **Goal:** Собрать компактную необрезанную проекцию, обрезать тело, посчитать ETag по необрезанному горизонту.
- **Requirements:** R5, R7, R8, R9, R10, R11, R12, R13, R14, R16. KTD1, KTD2, KTD4, KTD5, KTD6.
- **Dependencies:** none.
- **Files:** `app/domain/playlists/package_v3_from_playlists.rb`, `spec/domain/playlists/package_v3_from_playlists_spec.rb`. Copy horizon load, miss enqueue, inclusion, and URL memo into the v3 builder. Those helpers are private on `PackageFromPlaylists`, and KTD1 forbids changing that class. A new shared module is optional only if both builders can call it without changing v2 keys, ETag, or inclusion.
- **Approach:** Load the same current horizon playlists and enqueue missing dates. Build compact entries and the unclipped catalog. Hash that pair. Filter remaining entries with KTD5. Emit remaining catalog. Omit `screen_map`. Keep `RawJson` stitching if it stays clearer than one `JSON.generate` of the envelope.
- **Execution note:** Write the failing builder specs first, then the builder.
- **Test scenarios:**
  - Happy: two positions share media id 19. Catalog has one row. Each entry has `media_id` 19 and no `media` object.
  - Happy: `duration_ms` / `offset_ms` appear only when both columns exist, same as v2.
  - Edge: clip started 5s ago, duration 10s, stays. Clip ended 1s ago, gone. Future clip stays.
  - Edge: `duration_ms` 0 with `duration_seconds` 10 uses 10s, matching station parse.
  - Edge: `starts_at` nil is absent from the clipped body.
  - Edge: item without delivery attachment is omitted, same as v2.
  - Edge: closed-day empty playlist yields empty catalog and entries, no generate enqueue. Missing date enqueues generate.
  - Edge: ETag unchanged when `now` moves past a clip end and playlists plus URLs stay put. ETag changes when a catalog URL query changes.
  - Error: builder does not emit a remaining `media_id` missing from catalog.
- **Verification:** `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/playlists/package_v3_from_playlists_spec.rb spec/domain/playlists/package_from_playlists_spec.rb`

### U2. Hub v3 HTTP and frozen v2

- **Goal:** Отдать v3 по новому маршруту с тем же HTTP, что v2, и доказать, что v2 не сдвинулся.
- **Requirements:** R1, R2, R4, R5, R6, R12, R15. KTD1.
- **Dependencies:** U1.
- **Files:** `config/routes.rb`, `app/controllers/api/agent/v3/packages_controller.rb`, `spec/requests/api/agent/v3/packages_spec.rb`, `spec/requests/api/agent/v2/packages_spec.rb`, `specs/002-monitors-broadcast-tz/contracts/agent-api-v3.md`.
- **Approach:** v3 controller subclasses `Api::Agent::V1::BaseController`, calls the v3 builder, `stale?`, same Cache-Control as v2. Contract file freezes keys, clip, ETag, empty body, and no fallback. Existing v2 request spec stays green; add an assertion that v2 still nests `media`.
- **Test scenarios:**
  - Happy: authorized GET v3 returns 200, catalog, entries, header ETag, Cache-Control.
  - Happy: matching `If-None-Match` returns 304 and empty body, and does not serialize the body.
  - Edge: no current playlist on any horizon date returns 200 with empty catalog and entries, and enqueues generate.
  - Edge: partial miss, today present and tomorrow missing, returns today's remaining rows and enqueues generate (AE5).
  - Edge: 401 body matches v2.
  - Edge: v1 still returns `items`. v2 still returns nested `media` and `screen_map`.
  - Error: unauthenticated GET is 401, never 204.
- **Verification:** `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/requests/api/agent/v3/packages_spec.rb spec/requests/api/agent/v2/packages_spec.rb spec/requests/api/agent/v1/packages_spec.rb`

### U3. Hub docs and admin preview

- **Goal:** Оператор видит v3 рядом с v2. Глоссарий и инварианты называют новый URL.
- **Requirements:** R1, R4, R5. KTD8.
- **Dependencies:** U2.
- **Files:** `app/controllers/admin/stations_controller.rb`, `app/views/admin/stations/show.html.erb`, `config/locales/mediateca.ru.yml`, `config/locales/mediateca.en.yml`, `CONCEPTS.md`, `AGENTS.md`, `docs/solutions/architecture-patterns/playlist-as-airtime-projection.md`, `spec/requests/admin/stations_spec.rb`.
- **Approach:** Keep `@agent_package` as v2. Add `@agent_package_v3`. Show a second preview block with Flowbite classes. Update the Playlist sentence that currently names v2 as the new-agent URL. Name v3 in `AGENTS.md` invariants. Extend the architecture note: v2 frozen, v3 compact, miss still enqueues.
- **Test scenarios:**
  - Happy: admin station show still renders the v2 package JSON.
  - Happy: the same page renders the v3 catalog and entries. Extend the existing collapsed v2 package disclosure example with a parallel v3 disclosure.
- **Verification:** `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/requests/admin/stations_spec.rb`, then hub `bin/ci`.
- **Execution note:** Admin copy is Russian default locale plus English keys.

### U4. Station fetch and join v3

- **Goal:** Клиент читает v3, склеивает каталог, отвергает дыру.
- **Requirements:** R8, R9, R13, R17, R18. KTD2, KTD6.
- **Dependencies:** U2 live on the hub the station talks to. Unit tests can stub the hub.
- **Files:** `internal/hub/client.go`, `internal/hub/client_test.go`.
- **Approach:** `FetchPackage` calls `/api/agent/v3/package`. Decode catalog plus compact entries. Join into the existing runtime `Package` / `Entry.Media` shape so schedule and cache keep current fields. Missing catalog row or empty url/mime returns an error. Keep PackageHTTP timeouts, gzip, header ETag, 304, 401.
- **Execution note:** Characterization tests for current v2 decode stay as disk-load coverage in U5. Fetch tests move to v3 fixtures.
- **Test scenarios:**
  - Happy: v3 fixture with one catalog row and two entries joins both entries to the same url and mime. Request path is `/api/agent/v3/package`.
  - Happy: header ETag stored. 304 returns notModified. 401 returns unauthorized.
  - Edge: optional `duration_ms` still reaches the joined entry.
  - Error: timeline `media_id` absent from catalog fails decode.
  - Error: catalog row with empty url fails decode.
  - Error: HTTP client tests that still stub `/api/agent/v2/package` are updated to v3, except disk-upgrade tests in U5.
- **Verification:** `go test -race ./internal/hub/`

### U5. Station disk upgrade, ETag, cache want-set

- **Goal:** v2 снимок играет до первого v3 promote. Пустой decode не чистит кэш.
- **Requirements:** R19, R20, R21, R22, R23, R24. KTD3, KTD7.
- **Dependencies:** U4.
- **Files:** `internal/agent/agent.go`, `internal/agent/agent_test.go`.
- **Approach:** `loadDisk` keeps v2 unmarshal when `package.source` is absent. After successful v3 accept, persist joined package and `package.source` = `v3`. `fetchETag` returns empty until that marker exists. A v3 200 that fails join is a fetch error. `mediaItemsOf` walks joined entries. Pending v3 downloads keep current v2 media via `ReconcileKeep`. Promote prunes to the new catalog ids. Fetch error path stays.
- **Test scenarios:**
  - Happy: disk v2, first v3 200, cache not ready: current stays v2, pending is joined v3.
  - Happy: after v3 promote, disk has nested media and `package.source` v3. Restart loads it.
  - Edge: upgrade boot sends empty If-None-Match even if `package.etagheader` holds a v2 tag.
  - Edge: 304 on that first v3 poll does not replace the v2 current package.
  - Edge: covering still finds a started-not-ended clip present in the stored v3 list.
  - Error: compact v3 JSON unmarshaled with the v2 `Package` struct keeps non-empty entries and empty `Media`. That accept path does not promote and does not prune. Cache files of the v2 package remain.
  - Edge: joined empty catalog and empty entries may become current and prune, matching today's empty-package promote.
  - Error: v3 404 with v2 disk keeps playback. v3 404 with empty disk leaves no package.
  - Integration: play event still posts catalog media id.
- **Verification:** `go test -race ./internal/agent/ ./internal/hub/`

### U6. Station docs

- **Goal:** Контракт станции называет v3 fetch и v2 disk до первого promote.
- **Requirements:** R4, R17, R20.
- **Dependencies:** U5.
- **Files:** `README.md`, `internal/hub/client.go` comments that name the live fetch URL.
- **Approach:** Point current README fetch text at v3 and state that v2 remains the hub URL for binaries that have not been updated. Leave historical `docs/superpowers/` snapshots unchanged.
- **Test expectation:** none -- documentation only.
- **Verification:** companion plan and code comments that named `/api/agent/v2/package` as the live fetch path are updated where they describe current behavior.

---

## Verification Contract

Hub, from repo root, Postgres via Compose:

```bash
docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/playlists/package_v3_from_playlists_spec.rb spec/domain/playlists/package_from_playlists_spec.rb spec/requests/api/agent/v3/packages_spec.rb spec/requests/api/agent/v2/packages_spec.rb spec/requests/api/agent/v1/packages_spec.rb
docker compose exec -e RAILS_ENV=test web bin/ci
```

Station:

```bash
go test -race ./...
```

Behavioral gates:

- AE1–AE5 hold on the matching specs.
- A v2 fixture body is unchanged for the same playlists before and after adding the v3 builder.
- A modeled horizon with repeated media ids produces a v3 JSON whose catalog URL bytes are smaller than v2 repeated `media.url` bytes, and whose gzipped body is no larger than the gzipped v2 body for the same fixture. This is a spec assertion on fixture size, not a production measurement.

`bin/ci` on the hub runs only inside the `web` container with `RAILS_ENV=test`. After the branch is pushed and a PR exists, use PR CI instead of a second local `bin/ci`.

---

## Definition of Done

- U1–U6 meet their verification.
- v1 and v2 request specs pass unchanged in meaning.
- Updated station fetch path is v3. Unupdated station path remains v2.
- A v3 body that fails catalog join cannot promote and cannot prune the v2 cache. A successful empty v3 join may promote.
- Abandoned experiment code is removed from the diff.
- Hub PR and station PR are open. Station PR notes that hub v3 must be live first.
- No merge unless the user asks.

---

## System-Wide Impact

Package GET stays a read of current playlists plus enqueue on miss. Occupancy writers are untouched. Cache prune after the first v3 promote may drop media that appeared only on finished clips. That is intended. Play-event ingest stays playlist-based.

## Risks & Dependencies

- Station clock behind hub: a clip the hub already dropped can still be covering locally until the next 200. 304 keeps the last list, which reduces how often a just-ended covering row disappears. A 200 after content change can still drop a locally covering clip if the station clock lags. No grace in this plan.
- Long v3 GET: clip uses request `now`. Covering after store is local.
- Mixed fleet: admin still shows v2. Operators comparing preview to an updated station must open the v3 preview.
- Rollback of a v2-only binary after `package.source` is `v3` is out of scope. The joined disk still looks like v2 entries, but that path is untested.

## Documentation / Operational Notes

Roll out hub first. Watch one unupdated station: v2 200/304 and on-air unchanged. Then roll one station binary. Confirm disk v2 plays across the upgrade, then v3 promote. Keep v2 on the hub until the fleet is on v3. v2 removal is follow-up work.
