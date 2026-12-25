---
title: Agent Package Snapshot and Cheap Config - Plan
type: perf
date: 2026-12-25
deepened: 2026-12-25
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# Agent Package Snapshot and Cheap Config - Plan

**Target repo:** `mediateca-broadcast`

## Goal Capsule

- **Objective:** Станция и оператор снова получают быстрый ответ хаба: poll пакета v2/v3 и config перестают занимать все потоки Puma, а список станций в админке открывается без очереди. Замороженный `GET /api/agent/v1/package` остаётся прежним горячим путём, если агент его ещё зовёт.
- **Means:** Хаб хранит снимок горизонта v2/v3 и слоты таймлайна экранов; `304` и повторный `200` не пересобирают Playlist, config читает сохранённые слоты (KTD1, KTD2, KTD3, KTD4).
- **Authority:** Product Contract этого плана; `CONCEPTS.md` Playlist vs Rotation; freeze `GET /api/agent/v1/package` в `AGENTS.md`; контракты `specs/002-monitors-broadcast-tz/contracts/agent-api-v2.md`, `agent-api-v3.md`, `agent-api-v1.md` (config).
- **Stop if:** правка меняет тело или ETag `GET /api/agent/v2/package`, меняет семантику `GET /api/agent/v3/package`, меняет `GET /api/agent/v1/package`, делает Playlist occupancy writer, вызывает `GenerateForDate` внутри package GET или кладёт `ScreenLock` внутрь генерации.
- **Execution profile:** миграции и спеки в Docker с `RAILS_ENV=test`; завершение — `bin/ci` в контейнере `web`.
- **Finish:** implementer сдаёт снимок пакета, дешёвый config и обновлённые спеки. Деплой в этот план не входит.
- **Tail ownership:** только этот репозиторий. Бинарник станции не меняется.

---

## Product Contract

### Summary

Хаб кэширует горизонтный пакет v2/v3 и отдаёт `304` и повторный `200` без полной пересборки Playlist, пока входные данные снимка не изменились. `GET /api/agent/v1/config` читает слоты, записанные при генерации Playlist, и больше не обходит горизонт под lock станции на каждый poll. JSON станции остаётся прежним.

### Problem Frame

На проде оба воркера Puma упираются в CPU, пока станции опрашивают пакет и config. Контроллеры v2/v3 всегда вызывают `call_serialized`, затем `stale?`: даже `304` загружает current Playlist горизонта, подписывает URL и хеширует entries. `Agent::ConfigBuilder` держит `station.with_lock`, снова грузит те же items через `Agent::ScreenTimelines` и только потом зовёт `StreamChannels::Reconcile`. `Agent::RecordTelemetry` берёт `station.lock!` и ждёт тот же row lock. Страница станции в админке тоже зовёт `ConfigBuilder`. Список станций сам по себе дешёвый; тормозит очередь веб-процесса.

Горизонт станции с `offline_cache_hours: 24` — два дня в `locations.time_zone`. У крупных станций это десятки тысяч `playlist_items`. Поле `duration_ms` само размер дня не раздуло. Отдельные прошлые current-дни и superseded-версии остаются до 14-дневной очистки; это вне этого плана.

### Requirements

**Пакет v2/v3**

- R1. `GET /api/agent/v2/package` сохраняет текущие тело, ETag, `stale?` и `Cache-Control: private, must-revalidate`. ETag по-прежнему SHA-256 JSON массива `entries`. `generated_at` и `valid_until` в хеш не входят.
- R2. `GET /api/agent/v3/package` сохраняет текущую семантику: ETag — SHA-256 unclipped `{catalog, entries}`; тело `200` оставляет только незавершённые клипы; `304` допустим после конца клипа, пока unclipped горизонт не изменился.
- R3. Пока снимок валиден, запрос с совпавшим `If-None-Match` отвечает `304` без загрузки `playlist_items` горизонта и без подписи media URL.
- R4. Пока снимок валиден, ответ `200` собирается из снимка: v2 заново ставит `generated_at`, `valid_until` и `screen_map`; v3 заново клипает unclipped entries по `now` и пересобирает `catalog` оставшихся `media_id`.
- R5. Каждый GET v2/v3 package, включая валидный `304`, заново считает `horizon_dates` и ставит `Playlists::GenerateForDateJob` для дат без current Playlist. Inline `GenerateForDate` запрещён. Current Playlist закрытого дня с нулём позиций — не miss.
- R6. Смена набора дат горизонта, current Playlist id/version/`fingerprint`, signing bucket `Agent::BroadcastMediaUrl` или `offline_cache_hours` делает снимок недействительным. Ключ пересчитывается на каждом GET. Совпадение одного только `playlists.etag` снимок не подтверждает. `fingerprint: nil` отличается от прежнего значения. Совпадение ненулевого fingerprint при том же id/version снимок само по себе не сбрасывает.
- R7. Пока `GenerateForDateJob` ещё не заменил current Playlist, пакет читает ту же проекцию, что и сегодня: после удаления эфирного `MediaAsset` или снятия связей экрана с позициями JSON уже без этих строк. После persist нового current снимок соответствует новому горизонту.

**Config**

- R8. JSON `GET /api/agent/v1/config` не меняется: поля станции, экранов, wiring и `stream_port` те же, что отдаёт текущий `Agent::ConfigBuilder`.
- R9. Когда у каждого current Playlist горизонта есть сохранённые слоты экранов и ненулевой `fingerprint`, config не загружает `playlist_items` и не вызывает полный `Agent::ScreenTimelines`. Digest считается из сохранённых слотов тем же каноном, что сейчас. `fingerprint: nil` значит, что проекция уже могла измениться до regen: слоты не считаются готовыми.
- R10. Digest считается только для wired-экранов на момент запроса. Снятие wiring без regen убирает `stream_port` так же, как сейчас. Пустая лента не даёт digest и port.
- R11. Неполный горизонт: `StreamChannels::Reconcile` не мутирует реестр. Config по-прежнему не ставит regen в очередь.
- R12. `Agent::ConfigBuilder` больше не держит внешний `station.with_lock` на время расчёта таймлайна. `Reconcile` сохраняет свой lock. Телеметрия не ждёт обход `playlist_items`, но по-прежнему может ждать короткий lock `Reconcile`.

**Общие границы ответа**

- R13. `GET /api/agent/v1/package` не меняется.
- R14. Админский просмотр пакета станции и превью config на show используют тот же снимок/слоты, что агент. Превью пакета по-прежнему всегда `200` с телом.
- R15. Если снимка или слотов нет (первый запрос после деплоя, старый Playlist), хаб один раз собирает данные текущим тяжёлым путём, сохраняет результат и дальше идёт по дешёвому пути. `NULL` слотов значит «ещё не считали»; пустой день после persist хранит пустую карту, не `NULL`.
- R16. Проверка валидности и ответ `304` читают ключ и ETag снимка и не загружают JSON payload снимка.

### Actors

- A1. Station agent — poll v2 или v3 package и v1 config по Bearer token.
- A2. Operator — открывает `/admin/stations` и карточку станции, в том числе JSON пакета.

### Key Flows

- F1. Совпадающий `If-None-Match` при валидном снимке
  - **Trigger:** A1 повторяет GET package с ETag прошлого ответа.
  - **Actors:** A1
  - **Steps:** хаб пересчитывает ключ, ставит regen для missing дат, сравнивает ETag; payload снимка не читается.
  - **Outcome:** `304`, пустое тело, тот же ETag.
  - **Covered by:** R1, R2, R3, R5, R6, R16
- F2. Первый `200` после смены горизонта или bucket
  - **Trigger:** regen записал новый current Playlist, current стал dirty (`fingerprint: nil` после удаления media или экрана), наступила полночь location TZ, или сменился 24h signing bucket.
  - **Actors:** A1
  - **Steps:** снимок невалиден; один сборщик строит unclipped проекцию; снимок записывается; ответ `200` с новым или тем же контрактным телом.
  - **Outcome:** станция получает актуальный пакет; следующие poll идут по F1 или F3.
  - **Covered by:** R4, R5, R6, R7, R15
- F3. Повторный `200` без `If-None-Match`
  - **Trigger:** A1 запрашивает пакет без совпавшего ETag, снимок валиден.
  - **Actors:** A1
  - **Steps:** v2 restamp конверта; v3 reclip по `now`.
  - **Outcome:** `200` с контрактным телом без чтения items.
  - **Covered by:** R4
- F4. Poll config при готовых слотах
  - **Trigger:** A1 или A2 читает config; горизонт полный или нет.
  - **Actors:** A1, A2
  - **Steps:** хаб стыкует сохранённые слоты, фильтрует wiring, считает digest, затем `Reconcile`.
  - **Outcome:** тот же JSON, что сегодня; реестр меняется только при полном горизонте.
  - **Covered by:** R8, R9, R10, R11, R12

### Acceptance Examples

- AE1. **Covers R3 / F1.** Given станция уже получила v2 `200` и снимок валиден. When повторный GET с тем же `If-None-Match`. Then `304`, и запрос не подписывает media URL.
- AE2. **Covers R2 / R3.** Given v3 `200` и клип уже закончился, Playlist тот же. When GET с прежним `If-None-Match`. Then `304`.
- AE3. **Covers R4 / F3.** Given валидный v3 снимок и клип закончился. When GET без `If-None-Match`. Then `200` с укороченными `entries`/`catalog` и прежним ETag.
- AE4. **Covers R6.** Given валидный снимок. When signing bucket переходит на следующие 24h UTC без regen. Then следующий GET не отвечает `304` на старый ETag.
- AE5. **Covers R6.** Given горизонт дат станции. When в location TZ наступает следующий день. Then пакет больше не включает выпавший `for_date`.
- AE6. **Covers R5.** Given на дату горизонта нет current Playlist. When GET package. Then `200`, enqueue job этой даты, без inline generate.
- AE7. **Covers R6 / R7.** Given current Playlist со снимком, затем удалили эфирный `MediaAsset`; job ещё не отработал, items этого ассета уже удалены, fingerprint `nil`. When GET package с прежним `If-None-Match`. Then не `304`: тело и ETag совпадают с live-сборкой по оставшимся items.
- AE8. **Covers R9 / R10 / F4.** Given wired-экран и сохранённые слоты. When GET config. Then `stream_port` как у текущего `ConfigBuilder`, без загрузки items. When экран снимают с wiring. Then следующий config без `stream_port`.
- AE9. **Covers R11.** Given на горизонте не хватает current Playlist. When GET config. Then реестр `station_stream_channels` не меняется.
- AE10. **Covers R13.** Given тот же token. When GET `/api/agent/v1/package`. Then прежний overlapping-plan JSON.
- AE11. **Covers R5.** Given валидный снимок и всё ещё нет current Playlist на дату горизонта. When повторный GET с совпавшим `If-None-Match`. Then `304` и job этой даты снова в очереди.
- AE12. **Covers R16.** Given валидный снимок. When `304`. Then запрос не читает payload JSON снимка и не читает `playlist_items`.
- AE13. **Covers R6 / R7 / R9.** Given current Playlist со снимком и слотами, затем `Fleet::DestroyScreen` снял связи экрана с позициями; job ещё не отработал. When GET package и GET config. Then пакет и digest совпадают с live-сборкой: в `screen_ids` нет удалённого экрана.

### Success Criteria

- На валидном снимке `304` package не читает `playlist_items` горизонта и не читает payload снимка.
- На сохранённых слотах config не читает `playlist_items` горизонта.
- Существующие контрактные спеки v1 package, v2 package, v3 package и config остаются зелёными после правок ожиданий стоимости `304`.
- Повторный `304` при дырявом горизонте по-прежнему ставит `GenerateForDateJob`.
- После inplace-правки current-проекции (удаление эфирного media или связей экрана) пакет и config совпадают с сегодняшней live-сборкой ещё до persist regen.

### Scope Boundaries

- Кэш только `GET /api/agent/v2/package` и `GET /api/agent/v3/package`.
- Ускорение только `GET /api/agent/v1/config` через сохранённые слоты.
- Админские читатели этих же данных входят в план, потому что они делят горячий путь.

#### Deferred to Follow-Up Work

- Ускорение `POST /api/agent/v1/play_events` и сужение `Playlists::ResolvePlayEvent`.
- Более ранняя очистка superseded Playlist.
- Кэш media URL по asset id как отдельная оптимизация live-сборки.
- Добавление CPU/памяти web-контейнеру.
- Изменение миллисекундного пакетинга.

#### Outside this plan's identity

- Любое изменение JSON `GET /api/agent/v1/package`.
- Правки бинарника станции.

### Key Decisions

- **Кэш только v2 и v3.** Замороженный v1 package остаётся на `Agent::PackageBuilder`. `(session-settled: user-approved — chosen over also caching v1 package: v1 freeze is a separate contract)` Governs R1, R2, R13
- **Config читает сохранённые слоты экранов и считает digest на poll.** Каждый poll больше не обходит `playlist_items` горизонта. `(session-settled: user-approved — chosen over recomputing ScreenTimelines on every config poll: horizon walks saturate Puma)` Governs R8, R9, R12
- **Purge superseded и play events вне этого плана.** `(session-settled: user-approved — chosen over bundling those speedups: user limited the plan to package cache and cheaper config)` 

### Dependencies / Assumptions

- Агент продолжает слать `If-None-Match` и понимать `304` так же, как в контрактах v2/v3.
- После `GenerateForDate` persist current-проекция обычно не меняется до следующего persist. Исключения уже есть в коде: `MediaAsset` destroy удаляет `playlist_items` и обнуляет fingerprint current; `Fleet::DestroyScreen` удаляет `playlist_item_screens`. Live-пакет и `ScreenTimelines` видят это сразу.
- Test environment остаётся на `cache_store = :null_store`; снимок живёт в primary DB, поэтому спеки не зависят от Solid Cache.

### Sources / Research

- Прод-разбор 2026-12-25: package `304` и config держат Puma; индекс станций дешёвый.
- `docs/solutions/architecture-patterns/playlist-as-airtime-projection.md` — miss только enqueue, разные правила ETag v1/v2/v3, closed-day не miss.
- Контракт v3: `specs/002-monitors-broadcast-tz/contracts/agent-api-v3.md`.

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Снимок пакета хранится в primary PostgreSQL, не в Solid Cache.** Тело горизонта уже десятки мегабайт, `config/cache.yml` ограничивает Solid Cache `256.megabytes`, test store — `null_store`. Строка снимка на `(station_id, api_version)` переживает рестарт и доступна спекам. Governs R3, R4, R15
- KTD2. **Хранить unclipped проекцию и готовый ETag.** v2 хранит канонический JSON `entries` вместе с URL signing bucket. v3 хранит unclipped `catalog` и `entries`. `304` сравнивает сохранённый ETag. Повторный `200` не хеширует заново, кроме сборки конверта. Governs R1, R2, R3, R4
- KTD3. **Валидность снимка — отдельный ключ, не `playlists.etag`.** На каждом GET ключ пересчитывается: отсортированные `horizon_dates`, для каждой даты current playlist `id`/`version`/`fingerprint` либо маркер отсутствия, `offline_cache_hours`, location `time_zone`, signing bucket. `fingerprint: nil` — отдельное значение ключа (KTD6). `playlists.etag` — хеш генератора одного дня без URL и без stitch горизонта. Смена bucket или полуночи даёт miss без regen. Частичный горизонт хранит missing-маркеры; ETag считается по фактически включённым дням, как сегодня. Governs R5, R6, R7
- KTD4. **Слоты экрана пишутся на persist дня, digest горизонта считается на чтении config.** `ScreenTimelines` хеширует слоты всех дней горизонта вместе; дневной digest нельзя склеить в горизонтный. На `playlists` хранится JSON слотов по `screen_id` в том же виде, что `slots_from`. Config стыкует дни, сортирует как `slots_for`, фильтрует `ScreenWiring.wired?` и хеширует. Fingerprint skip слоты не переписывает. `fingerprint: nil` или `NULL` слотов: один раз live `ScreenTimelines` и backfill только current. Governs R9, R10, R15
- KTD5. **Промах снимка собирает один процесс на станцию и версию API.** Namespace advisory lock — `874_203`, не `874_201` и не `874_202`. Lock сессионный, не xact: запись снимка вне транзакции regen. После lock повторно читают снимок. Под lock один проход current Playlist горизонта; upsert пишет ключ, ETag и payload вместе. Если ключ успел смениться, строку не публикуют. `GenerateForDate` снимок не пишет. После persist job может прогреть снимок тем же miss-path. Package GET не вызывает `GenerateForDate`. Ждущий miss path сегодня тоже секунды; single-flight убирает параллельные полные сборки, контракт станции `503` не вводит. Governs R5, R15
- KTD6. **Inplace-правка current до regen делает снимок и слоты грязными.** `MediaAsset` destroy удаляет items этого ассета, обнуляет fingerprint current и ставит regen. `Fleet::DestroyScreen` снимает `playlist_item_screens` и ставит regen, не трогая fingerprint. Пока job не записал новый current, live-пакет и config уже другие. Destroy экрана тоже обнуляет fingerprint затронутых current Playlist. Fingerprint skip с ненулевым совпадающим fingerprint снимок и слоты не сбрасывает. Governs R6, R7, R9
- KTD7. **Внешний lock `ConfigBuilder` снимается.** Чтение слотов и wiring идёт без `station.with_lock`. `Reconcile` оставляет свой lock. Это убирает ожидание телеметрии на обходе горизонта. Governs R12
- KTD8. **Админский JSON пакета читает тот же снимок, что агент.** Оператор видит ту же проекцию; отдельный live-rebuild не нужен. Governs R14
- KTD9. **Bake-off не запускался.** Solid Cache против primary DB сравнимы по уже известным ограничениям размера и `null_store`; отдельная разработка кандидатов не нужна.

### High-Level Technical Design

Направление реализации, не спецификация классов.

```mermaid
flowchart LR
  gen[GenerateForDate persist]
  slots[Per-screen slots on playlist]
  snap[Station package snapshot]
  pkg[v2/v3 package GET]
  cfg[v1 config GET]
  rec[StreamChannels Reconcile]
  gen --> slots
  pkg -->|miss| snap
  pkg -->|hit| snap
  cfg --> slots
  cfg --> rec
```

```mermaid
sequenceDiagram
  participant Agent
  participant PackageGET
  participant Snapshot
  participant LiveBuild
  Agent->>PackageGET: GET with If-None-Match
  PackageGET->>Snapshot: read validity and etag
  alt snapshot valid and etag matches
    PackageGET-->>Agent: 304
  else snapshot valid and 200 needed
    PackageGET->>Snapshot: unclipped projection
    PackageGET-->>Agent: 200 restamp or reclip
  else snapshot missing or stale
    PackageGET->>LiveBuild: horizon items and URLs
    LiveBuild->>Snapshot: write unclipped projection
    PackageGET-->>Agent: 200 or 304
  end
```

```mermaid
sequenceDiagram
  participant Caller
  participant Config
  participant Slots
  participant Reconcile
  Caller->>Config: GET config
  alt every horizon playlist has slots
    Config->>Slots: stitch and hash wired screens
  else slots missing or fingerprint nil
    Config->>Slots: live ScreenTimelines then backfill
  end
  Config->>Reconcile: digests and horizon_complete
  Reconcile-->>Config: stream ports
  Config-->>Caller: unchanged JSON
```

Валидность слотов:

```mermaid
stateDiagram-v2
  [*] --> Missing
  Missing --> Ready: persist or live backfill
  Ready --> Ready: fingerprint skip
  Ready --> Stale: regen persist or fingerprint nil
  Stale --> Ready: live backfill
```

Валидность снимка:

```mermaid
stateDiagram-v2
  [*] --> Missing
  Missing --> Ready: live miss build
  Ready --> Ready: fingerprint skip
  Ready --> Stale: key change including fingerprint nil or regen persist or horizon date or signing bucket
  Stale --> Ready: single-flight rebuild
```

### Assumptions

- Один ряд снимка на станцию и версию API достаточен: новый валидный горизонт перезаписывает предыдущий.
- Подпись URL на miss по-прежнему идёт через `Agent::BroadcastMediaUrl`. Отдельный кэш URL в этот план не входит.
- Админский show после удешевления `ConfigBuilder` больше не держит Puma на обходе items.

### Sequencing

1. U1 схема и запись слотов.
2. U2 config читает слоты.
3. U3 снимок пакета и ключ валидности.
4. U4 контроллеры агента и админки.
5. U5 институциональная заметка и контрактные пометки, если текст сейчас утверждает полную пересборку на каждый GET.

U2 можно вести после U1 параллельно с U3. U4 зависит от U3.

### System-Wide Impact

- Station agent: те же URL и JSON; дешевле `304` и config.
- Operator admin: show config и JSON пакета делят снимок/слоты. Превью пакета всегда `200` и для v3 клипает по `now`.
- Telemetry и `Screens::Synchronize` по-прежнему берут row lock станции; выигрыш только в том, что config больше не держит lock на обходе items.
- `Playlists::PurgeExpiredJob` снимки не чистит: ключ сам отваливается, когда current id горизонта меняются.
- v1 package остаётся отдельным горячим путём, если агент его ещё зовёт.

### Risks

- Ложный `304` после полуночи или bucket roll, если ключ не пересчитан на GET. Mitigation: KTD3.
- `304` без enqueue оставит дыру горизонта. Mitigation: R5 на каждом GET.
- Запись снимка из `GenerateForDate` даст рваный горизонт. Mitigation: KTD5, снимок только miss/warm path.
- `NULL` слотов, принятый за пустой день, снимет `stream_port`. Mitigation: R15.
- Снимок или слоты после удаления media или экрана отдадут старый JSON до regen. Mitigation: KTD6, fingerprint в ключе, dirty current идёт live-путём.
- Расхождение digest, если канон слотов разъедется с `ScreenTimelines`. Mitigation: общий канон в U1.
- Stampede live-сборки на холодном старте. Mitigation: lock `874_203` и прогрев после persist.
- `200` большого v2/v3 всё ещё сериализует JSON; выигрыш продакшена держится на доле `304`. Mitigation: R16; полный `200` остаётся контрактным.
- Рост primary DB на unclipped JSON двух версий API. Mitigation: одна строка на станцию и версию, перезапись на miss.
- Откат миграции безопасен как сброс кэша: старый код игнорирует новые колонки/таблицу и идёт live-путём.

---

## Implementation Units

### U1. Persist per-screen timeline slots

- **Goal:** Каждый новый current Playlist несёт слоты экранов в каноне `Agent::ScreenTimelines`.
- **Requirements:** R9, R15. Decisions: KTD4.
- **Dependencies:** none
- **Files:**
  - Create: `db/migrate/*_add_timeline_slots_to_playlists.rb`
  - Modify: `db/schema.rb`
  - Modify: `app/domain/playlists/generate_for_date.rb`
  - Modify: `app/domain/agent/screen_timelines.rb`
  - Modify: `app/models/playlist.rb`
  - Test: `spec/domain/playlists/generate_for_date_spec.rb`
  - Test: `spec/domain/agent/screen_timelines_spec.rb`
- **Approach:**
  1. Добавить на `playlists` nullable JSON object слотов без DB default и без data backfill. `NULL` — ещё не считали. Persist пишет карту, для пустого дня — `{}`.
  2. Вынести построение слота и сортировку в одно место, которым пользуются persist и `ScreenTimelines`.
  3. Писать слоты в той же транзакции, что insert items, после появления `playlist_item_screens`.
  4. Fingerprint skip не пересчитывает слоты.
- **Patterns to follow:** `Playlists::GenerateForDate#persist`; канон слота в `Agent::ScreenTimelines#slots_from`.
- **Execution note:** Сначала зафиксировать спекой, что слоты нового Playlist дают тот же digest, что live `ScreenTimelines` на том же горизонте.
- **Test scenarios:**
  - Happy path: persist дня с wired-слотом записывает слот экрана с `for_date`, offset, `starts_at`, duration, `media_id` и ms-полями при `millisecond_timing?`.
  - Happy path: closed-day Playlist с нулём items пишет пустую карту слотов.
  - Edge: item без delivery attachment в слот не попадает, как в `ScreenTimelines`.
  - Edge: fingerprint skip оставляет ту же строку Playlist и те же слоты; старая строка с `NULL` слотов так и остаётся `NULL` до lazy backfill.
  - Integration: stitch сохранённых слотов двух дней горизонта даёт тот же digest, что live `ScreenTimelines`.
- **Verification:** Генератор пишет слоты; live digest и digest из слотов совпадают на фикстуре горизонта.

### U2. Serve config from stored slots

- **Goal:** Config и админский show перестают грузить items горизонта, когда слоты есть.
- **Requirements:** R8, R9, R10, R11, R12, R14, R15. Decisions: KTD4, KTD7.
- **Dependencies:** U1
- **Files:**
  - Modify: `app/domain/agent/config_builder.rb`
  - Modify: `app/domain/agent/screen_timelines.rb`
  - Modify: `app/controllers/api/agent/v1/configs_controller.rb` only if the call site must change
  - Test: `spec/domain/fleet/destroy_screen_spec.rb`
  - Test: `spec/domain/agent/config_builder_spec.rb`
  - Test: `spec/requests/api/agent/v1/configs_spec.rb`
  - Test: `spec/requests/admin/stations_spec.rb`
- **Approach:**
  1. `ConfigBuilder` читает current Playlist горизонта без `includes` items, если у всех строк слоты уже записаны и fingerprint не `nil`.
  2. Если хотя бы у одной current-строки слоты `NULL` или fingerprint `nil`, вызвать текущий `ScreenTimelines` и дописать слоты только current-строкам с `timeline_slots IS NULL` либо `fingerprint IS NULL`. Superseded не трогать.
  3. Digest считать только для сейчас wired-экранов.
  4. `horizon_complete` по-прежнему: на каждую дату горизонта есть current Playlist, включая пустой closed day.
  5. Убрать внешний `station.with_lock` вокруг таймлайна; `Reconcile` не менять по смыслу реестра.
- **Patterns to follow:** текущие примеры `spec/domain/agent/config_builder_spec.rb` про общий port, incomplete horizon и снятие wiring.
- **Test scenarios:**
  - Happy path: после persist слотов config возвращает прежний payload и `stream_port`.
  - Happy path: два экрана с одинаковыми слотами делят port.
  - Edge: unwired экран остаётся в списке без `stream_port`; stored slots это не обходят.
  - Edge: пустая лента wired-экрана не открывает channel.
  - Edge: incomplete horizon не мутирует `station_stream_channels`.
  - Edge: config не enqueue `GenerateForDateJob`.
  - Integration: Playlist без слотов один раз идёт через live `ScreenTimelines`, после этого слоты заполнены.
  - Integration: `NULL` слотов не трактуется как пустая лента и не снимает port до backfill.
  - Integration: regen, supersede во время config poll, не оставляет cheap path на superseded id.
  - Integration: снятие `network_registered` убирает channel на следующем config.
  - Integration: после destroy эфирного media config digest совпадает с live `ScreenTimelines` до regen.
  - Covers AE13. После `Fleet::DestroyScreen` digest совпадает с live-сборкой до regen.
- **Verification:** Существующие config-спеки зелёные; новый пример доказывает отсутствие загрузки items на готовых слотах.

### U3. Station package snapshots

- **Goal:** Появился снимок unclipped v2/v3 и дешёвая проверка валидности.
- **Requirements:** R1, R2, R5, R6, R7, R15, R16. Decisions: KTD1, KTD2, KTD3, KTD5, KTD6.
- **Dependencies:** none
- **Files:**
  - Create: `db/migrate/*_create_station_package_snapshots.rb`
  - Create: `app/models/station_package_snapshot.rb`
  - Create: `app/domain/playlists/package_snapshot.rb`
  - Modify: `app/models/station.rb`
  - Modify: `app/jobs/playlists/generate_for_date_job.rb`
  - Modify: `app/domain/fleet/destroy_screen.rb`
  - Modify: `db/schema.rb`
  - Test: `spec/domain/playlists/package_snapshot_spec.rb`
  - Test: `spec/models/station_package_snapshot_spec.rb`
  - Test: `spec/models/media_asset_spec.rb`
  - Test: `spec/domain/fleet/destroy_screen_spec.rb`
- **Approach:**
  1. Таблица снимка: станция `ON DELETE CASCADE`, версия API только `v2`/`v3`, ключ валидности KTD3, ETag, unclipped payload — все NOT NULL. Уникальность `(station_id, api_version)`. `Station` уничтожает снимки вместе с собой. FK на `playlists` нет.
  2. Live miss вызывает существующий builder без смены JSON. v2 payload хранит те же байты `entries`, что вошли в ETag. v3 payload — unclipped `catalog` и `entries`.
  3. Частичный снимок допустим только с missing-маркерами в ключе. Появление новой current-строки меняет ключ.
  4. Single-flight KTD5: lock `874_203`, повторное чтение, согласованный горизонт, атомарный upsert.
  5. Signing bucket брать из того же 24h UTC правила, что `Agent::BroadcastMediaUrl`. В test/dev proxy URL bucket всё равно входит в ключ.
  6. Ключ включает fingerprint current-строк; `nil` инвалидирует снимок, per KTD3 и KTD6. `Fleet::DestroyScreen` обнуляет fingerprint затронутых current Playlist.
  7. `304`/validity читают ключ и ETag без payload, per R16.
  8. После `GenerateForDate` persist можно поставить прогрев снимка; сам persist снимок не пишет.
  9. Down migration удаляет кэш; live-путь остаётся корректным.
- **Patterns to follow:** `Playlists::PackageFromPlaylists` и `Playlists::PackageV3FromPlaylists`; miss/enqueue как сейчас.
- **Test scenarios:**
  - Happy path: первый fetch строит снимок; второй fetch с тем же ключом не вызывает builder.
  - Happy path: v2 ETag снимка равен SHA-256 тех же байт `entries`, что у live-сборки.
  - Happy path: v3 ETag снимка равен SHA-256 unclipped live-сборки.
  - Edge: смена current playlist id делает снимок невалидным.
  - Edge: travel через полночь location TZ делает снимок невалидным.
  - Edge: travel через границу 24h UTC bucket делает снимок невалидным.
  - Edge: missing horizon date enqueue job и не вызывает `GenerateForDate`.
  - Edge: closed-day current не считается miss.
  - Edge: после destroy эфирного media снимок невалиден; live ETag совпадает со сборкой по оставшимся items.
  - Edge: после `Fleet::DestroyScreen` снимок невалиден до regen; live `screen_ids` без удалённого экрана.
  - Edge: fingerprint skip с тем же ненулевым fingerprint оставляет снимок пригодным.
  - Edge: validity/`304` не загружает payload column.
  - Edge: `GenerateForDate` persist не создаёт и не обновляет строку снимка.
  - Error: два одновременных miss одной станции и версии пишут один снимок; оба читателя получают один ETag.
  - Error: regen во время miss либо отбрасывает запись, либо публикует ключ уже с новой current-строкой.
- **Verification:** Снимок читается без items, когда ключ совпал; miss совпадает с сегодняшним live ETag.

### U4. Package controllers and admin preview

- **Goal:** Агентский `304`/`200` и админский JSON пакета идут через снимок.
- **Requirements:** R1, R2, R3, R4, R5, R13, R14, R16. Decisions: KTD2, KTD8.
- **Dependencies:** U3
- **Files:**
  - Modify: `app/controllers/api/agent/v2/packages_controller.rb`
  - Modify: `app/controllers/api/agent/v3/packages_controller.rb`
  - Modify: `app/controllers/admin/station_packages_controller.rb`
  - Modify: `app/domain/playlists/package_from_playlists.rb` only if a shared horizon helper is extracted without JSON change
  - Modify: `app/domain/playlists/package_v3_from_playlists.rb` only if a shared horizon helper is extracted without JSON change
  - Test: `spec/requests/api/agent/v2/packages_spec.rb`
  - Test: `spec/requests/api/agent/v3/packages_spec.rb`
  - Test: `spec/requests/admin/station_packages_spec.rb`
  - Test: `spec/domain/playlists/package_from_playlists_spec.rb`
  - Test: `spec/domain/playlists/package_v3_from_playlists_spec.rb`
  - Test: `spec/requests/api/agent/v1/packages_spec.rb`
- **Approach:**
  1. Контроллер пересчитывает ключ, enqueue missing dates (R5), затем читает валидный снимок без payload. `stale?` остаётся на сохранённом ETag.
  2. Валидный `304` не вызывает live builder, не подписывает URL и не читает payload снимка.
  3. Валидный `200` restamp/`reclip` по R4. Общая `unfinished?` логика v3 остаётся одна.
  4. Невалидный или отсутствующий снимок идёт через U3 miss path.
  5. Обновить спеки стоимости `304`: больше не требовать вызов `BroadcastMediaUrl` на совпавшем `If-None-Match`.
  6. v1 package request spec не менять по смыслу ответа.
- **Patterns to follow:** текущие `PackagesController#show`; `SerializedPackage` конверт.
- **Execution note:** Сначала поправить request-спеки AE1–AE3 и AE10, затем контроллеры.
- **Test scenarios:**
  - Covers AE1. Повторный v2 GET с тем же ETag даёт `304` и не подписывает URL.
  - Covers AE2. v3 `304` после конца клипа при том же горизонте.
  - Covers AE3. v3 `200` без `If-None-Match` после конца клипа отдаёт укороченное тело и прежний ETag.
  - Covers AE4. После bucket roll старый ETag больше не даёт `304`.
  - Covers AE5. После полуночи location TZ пакет не содержит выпавший день.
  - Covers AE6. Missing date по-прежнему enqueue и `200`.
  - Covers AE11. Повторный `304` при missing date снова enqueue job.
  - Covers AE12. `304` не читает payload снимка.
  - Happy path: v2 `200` из снимка содержит свежие `generated_at`/`valid_until` и прежние `entries`/`screen_map`/`etag`.
  - Integration: админский JSON v2/v3 совпадает с агентским `200` на тех же данных.
  - Covers AE10. v1 package JSON не меняется.
  - Edge: после supersede current прежний `If-None-Match` даёт `200` и новый ETag.
  - Covers AE7. После destroy эфирного media прежний `If-None-Match` даёт `200` и новый ETag без этого media.
  - Covers AE13. После уничтожения экрана пакет совпадает с live `screen_ids`.
- **Verification:** Контрактные request-спеки v1/v2/v3 зелёные; `304` на валидном снимке дешёвый.

### U5. Document the new read path

- **Goal:** Следующая правка пакета не вернёт полную пересборку на каждый GET.
- **Requirements:** R3, R9, R13.
- **Dependencies:** U2, U4
- **Files:**
  - Modify: `docs/solutions/architecture-patterns/playlist-as-airtime-projection.md`
  - Modify: `specs/002-monitors-broadcast-tz/contracts/agent-api-v2.md` only if the text claims a rebuild on every GET
  - Modify: `specs/002-monitors-broadcast-tz/contracts/agent-api-v3.md` only if the text claims a rebuild on every GET
- **Approach:**
  1. Записать, что JSON и ETag не меняются, а чтение может идти из снимка.
  2. Записать, что config digest берётся из слотов persist, wiring читается live.
  3. Записать lock namespace `874_203` и запрет писать снимок внутри `GenerateForDate`.
- **Test expectation:** none -- documentation only
- **Verification:** Заметка называет снимок, ключ валидности и fallback live-сборки.

---

## Verification Contract

| Gate | Command | Applies to |
|---|---|---|
| Targeted specs | `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/playlists/package_snapshot_spec.rb spec/domain/playlists/generate_for_date_spec.rb spec/domain/agent/screen_timelines_spec.rb spec/domain/agent/config_builder_spec.rb spec/requests/api/agent/v2/packages_spec.rb spec/requests/api/agent/v3/packages_spec.rb spec/requests/api/agent/v1/configs_spec.rb spec/requests/api/agent/v1/packages_spec.rb spec/requests/admin/station_packages_spec.rb spec/models/media_asset_spec.rb spec/domain/fleet/destroy_screen_spec.rb` | U1–U4 |
| Full CI | `docker compose exec -e RAILS_ENV=test web bin/ci` | finish |

Не запускать `bin/ci` и RSpec на хосте. Не указывать `RAILS_ENV` нельзя: контейнер по умолчанию development.

Продуктовая проверка после выкладки, когда оператор её запросит: `304` v2 и config на загруженной станции больше не длятся секунды; `/admin/stations` не стоит в очереди из-за этих poll.

---

## Definition of Done

- R1–R16 выполнены, AE1–AE13 покрыты спеками.
- U1–U5 закрыты; брошенный код промежуточных попыток удалён.
- `GET /api/agent/v1/package` не изменён.
- `GenerateForDate` не пишет `station_package_snapshots`.
- `bin/ci` в Docker `web` с `RAILS_ENV=test` зелёный.
- Снимок и слоты не требуют смены бинарника станции.

---

## Appendix

### Validity key fields

Снимок валиден только когда совпали все поля:

- `station_id` and `api_version`
- sorted `Playlists::EnqueueRegen.horizon_dates`
- each date's current playlist `id`, `version`, and `fingerprint`, or a missing marker
- `stations.offline_cache_hours`
- `locations.time_zone`
- `Agent::BroadcastMediaUrl` 24h UTC signing bucket

`fingerprint: nil` is distinct from the previous value and invalidates the snapshot. A matching non-nil fingerprint with the same current id/version does not.

### Current hot path

- `app/controllers/api/agent/v2/packages_controller.rb` and v3 twin: always `call_serialized`, then `stale?`.
- `app/domain/playlists/package_from_playlists.rb`: ETag hashes `entries` only; envelope timestamps are outside the hash.
- `app/domain/playlists/package_v3_from_playlists.rb`: ETag hashes unclipped projection; `200` clips by `now`.
- `app/domain/agent/config_builder.rb`: outer `station.with_lock` around `ScreenTimelines` and `Reconcile`.
- `app/domain/agent/record_telemetry.rb`: `station.lock!`.
- `playlists.etag` is the generator hash of one day, not the agent package ETag.
