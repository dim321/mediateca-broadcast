---
title: Playlist Regen Queue Protection - Plan
type: fix
date: 2026-12-28
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# Playlist Regen Queue Protection - Plan

**Target repo:** `mediateca-broadcast`

## Goal Capsule

- **Objective:** Станция и оператор получают горизонтный плейлист после удаления экрана во время генерации, а очередь задач regen не заполняется дублями, пока на дату горизонта ещё нет current.
- **Means:** Генератор пересобирает день из живых экранов, `EnqueueRegen` не ставит вторую задачу той же станции и даты, пока первая waiting (а miss — и пока claimed), и пропускает станции, которые `GenerateForDate` всё равно пропустит как `missing_portrait` (KTD1, KTD2, KTD3).
- **Authority:** Product Contract этого плана; `CONCEPTS.md` Playlist vs Rotation; freeze `GET /api/agent/v1/package` в `AGENTS.md`; `docs/solutions/architecture-patterns/playlist-as-airtime-projection.md`; план снимка пакета `docs/plans/2026-12-25-1724-perf-agent-package-config-cache-plan.md` (R5: miss только enqueue, GET не генерирует inline).
- **Stop if:** правка вызывает `GenerateForDate` внутри package GET, кладёт `Airtime::ScreenLock` внутрь генерации, меняет JSON пакета v2/v3 или config, пишет sentinel current вместо skip `missing_portrait`, или дедупит regen семафором `limits_concurrency` с `on_conflict: :discard`.
- **Execution profile:** спеки в Docker с `RAILS_ENV=test`; завершение — `bin/ci` в контейнере `web`.
- **Finish:** implementer сдаёт защиту генератора, дедуп waiting regen, политику enqueue для негенерируемой станции и обновлённые спеки. Деплой и чистка прода в этот план не входят.
- **Tail ownership:** только этот репозиторий.

---

## Product Contract

### Summary

Если экран исчезает во время генерации дня и оставшиеся экраны ещё могут дать портрет, job пересобирает remaining screens и пишет current без `ForeignKeyViolation`. Если remaining экраны дают skip `missing_portrait`, Playlist не пишется. Пока идентичная задача ещё ждёт или уже выполняется, повторный poll не размножает её. Событийный occupy во время running generate ставит одну follow-up задачу. Станция, которая не может получить портрет даже через default template, не ставит бесконечный regen; появление генерируемого экрана снова открывает enqueue.

### Problem Frame

`Playlists::GenerateForDate` берёт `StationDateLock` (`874_202`) и в начале транзакции читает экраны. `Fleet::DestroyScreen` и кабинетный `Screen#destroy!` этот lock не берут. Между `build_entries` и `PlaylistItemScreen.insert_all!` строка `screens` может исчезнуть: PostgreSQL отвечает `Key (screen_id)=… is not present`, job падает, current остаётся грязным или дата остаётся miss.

Параллельно каждый GET v2/v3 package (включая `304`), admin show, admin package JSON и прогрев `PackageSnapshot` после job вызывают `EnqueueRegen`, если на дате горизонта нет current. `pairs.uniq` действует только внутри одного вызова. `GenerateForDateJob` не ограничен по concurrency. Пока `missing_portrait` не пишет строку, miss живёт на каждом poll. Прогрев снимка после skip снова видит miss и ставит новые jobs: цикл кормит себя без агента. На инциденте 27 декабря это дало миллионы `GenerateForDateJob` и отодвинуло FIFO recurring.

Контракт снимка пакета требует enqueue на miss. Этот план сохраняет enqueue у генерируемой станции и делает повтор безопасным.

### Requirements

**Генерация при исчезнувшем экране**

- R1. Если во время `GenerateForDate` экран станции удалили и оставшиеся экраны ещё генерируемы по R9, сервис пишет current из remaining screens и актуальной occupancy. Если remaining экраны дают skip `missing_portrait`, Playlist не пишется (R4). В пределах потолка попыток job не падает с FK на `playlist_item_screens.screen_id`.
- R2. Пересборка заново читает экраны, портреты, occupying plans и fingerprint. Выкинуть мёртвые `screen_id` из уже посчитанных emissions недостаточно. Позиция без экранов не пишется.
- R3. `GenerateForDate` по-прежнему не берёт `Airtime::ScreenLock`. `Fleet::DestroyScreen` не обязан брать `StationDateLock`.
- R4. Skip `missing_portrait` по-прежнему не пишет Playlist. Closed-day current с нулём позиций остаётся не miss.

**Очередь regen**

- R5. Пока для пары station+date уже есть waiting `GenerateForDateJob` (ещё не claimed и не failed), новый enqueue той же пары не создаёт вторую задачу. Miss-читатели (package GET/`304`, admin show, admin package JSON, прогрев снимка) также не ставят follow-up, пока идентичная задача claimed. Force regen miss-only не является: это событийный `from_station`.
- R6. Если идентичная задача уже running, occupy, cancel, reschedule, destroy и прочие событийные писатели regen ставят follow-up. Miss-читатель follow-up не ставит: пока current нет, повторный poll не должен размножать running generate.
- R7. Package GET, включая валидный `304`, по-прежнему не вызывает `GenerateForDate` inline. JSON и ETag пакета v2/v3 не меняются. `GET /api/agent/v1/package` и `GET /api/agent/v1/config` не меняются. Config regen не ставит.
- R8. Current Playlist закрытого дня с нулём позиций по-прежнему не считается miss и не ставит regen.

**Негенерируемая станция**

- R9. Станция генерируема тогда и только тогда, когда `GenerateForDate` сможет получить хотя бы один портрет: экран уже имеет `broadcast_portrait`, либо есть экран без портрета и default template, который `Portraits::CopyTemplate` скопирует. Отсутствие association `broadcast_portrait` само по себе станцию не глушит.
- R10. Пока станция не генерируема, `EnqueueRegen` не ставит `GenerateForDateJob`. Повторные poll, show и прогрев снимка после skip очередь не растят.
- R11. Когда станция снова становится генерируемой, miss-читатель снова ставит regen. Создание экрана в админке, которое делает станцию генерируемой, тоже ставит `from_screen`. Появление default template не обязано обходить флот в этом плане: следующий poll или show открывает enqueue. `DispatchHorizonJob` по-прежнему ставит `GenerateStationHorizonJob`, который генерирует inline и `EnqueueRegen` не вызывает.
- R12. Исключение из R5 плана снимка пакета: негенерируемая станция на miss не ставит job. Тело пакета при miss остаётся пустыми `entries`.

### Actors

- A1. Station agent — poll v2 или v3 package по Bearer token.
- A2. Operator — карточка станции, JSON пакета, создание и удаление экрана, force regen.
- A3. Client manager — occupy/cancel в кабинете; кабинетный destroy экрана.
- A4. Solid Queue worker — исполняет `GenerateForDateJob` и inline `GenerateStationHorizonJob`.

### Key Flows

- F1. Повторный miss poll при waiting job
  - **Trigger:** A1 повторяет GET package, current на дату горизонта ещё нет, job этой пары уже waiting.
  - **Actors:** A1, A4
  - **Steps:** miss-читатель вызывает `EnqueueRegen`; waiting-проверка видит уже стоящую задачу; второй `perform_later` не происходит; GET не генерирует inline.
  - **Outcome:** в очереди одна waiting задача на station+date.
  - **Covered by:** R5, R7
- F2. Occupy во время running generate
  - **Trigger:** A3 занимает слот, пока job той же станции и даты уже claimed.
  - **Actors:** A3, A4
  - **Steps:** `EnqueueRegen` видит running, не waiting, и ставит follow-up; после первой генерации follow-up перечитывает occupancy.
  - **Outcome:** follow-up ставится; новая коммерция попадает в current без ожидания 15-минутного горизонта. Повторный miss poll во время того же running job вторую задачу не ставит (R5).
  - **Covered by:** R5, R6
- F3. Экран удалён между build и insert
  - **Trigger:** A2 или A3 удаляет экран, пока generate уже собрал emissions.
  - **Actors:** A2, A3, A4
  - **Steps:** persist видит другой набор экранов или ловит `InvalidForeignKey`; сервис заново берёт lock и собирает день из оставшихся экранов.
  - **Outcome:** если remaining экраны генерируемы, current соответствует им; если remaining дают `missing_portrait`, Playlist не пишется. Job успешен, если попытки не исчерпаны.
  - **Covered by:** R1, R2, R3
- F4. Негенерируемая станция и первый подходящий экран
  - **Trigger:** у станции нет портрета и нет default template; затем оператор создаёт экран при существующем default template либо появляется портрет.
  - **Actors:** A1, A2
  - **Steps:** miss-читатели не ставят job, пока R9 ложно; после create или следующего miss при истинном R9 regen снова ставится.
  - **Outcome:** очередь не растёт на skip-цикле; генерация возобновляется без ручной чистки.
  - **Covered by:** R9, R10, R11, R12

### Acceptance Examples

- AE1. Covers R1, R2. Дано: два экрана с портретами, план только на удаляемом. Когда generate уже начал работу и этот экран удалили до успешного persist. Тогда job пишет current без коммерции удалённого плана, без FK и без позиций с пустым `screen_ids`.
- AE2. Covers R5. Дано: генерируемая станция без current на завтра. Когда два GET package подряд. Тогда `GenerateForDateJob` на эту дату ставится один раз, пока первая задача waiting или claimed.
- AE3. Covers R6. Дано: job даты D уже running и current на D уже есть. Когда occupy на D. Тогда ставится ещё один `GenerateForDateJob` на D.
- AE4. Covers R9, R10. Дано: станция с экраном без портрета и без default template. Когда N poll и один `GenerateForDateJob.perform_now`. Тогда после skip очередь не получает новых regen с этих poll и с прогрева снимка.
- AE5. Covers R9. Дано: экран без скопированного портрета, default template есть. Когда miss poll. Тогда regen ставится.
- AE6. Covers R11. Дано: станция была негенерируемой. Когда админ создаёт экран и default template уже есть. Тогда `from_screen` ставит горизонтный regen.
- AE7. Covers R4, R8. Дано: current закрытого дня с нулём позиций. Когда poll. Тогда regen не ставится.
- AE8. Covers R7. Дано: miss горизонта. Когда GET v2/v3. Тогда `GenerateForDate` не вызывается внутри запроса; тело miss остаётся пустыми `entries`.

### Success Criteria

- Повторный miss poll генерируемой станции не увеличивает число `GenerateForDateJob` той же station+date, пока первая waiting или claimed.
- Негенерируемая станция после skip и N poll оставляет очередь без новых regen этой станции.
- Гонка delete-during-generate в пределах трёх попыток заканчивается успешным current remaining screens либо skip `missing_portrait`, а не failed FK. После потолка job может остаться failed.
- Occupy во время running generate ставит follow-up.

### Scope Boundaries

- Деплой, повторная чистка продакшен-очереди, смена JSON пакета или config.
- Inline `GenerateForDate` на GET.
- Sentinel current вместо skip `missing_portrait`.
- Перенос `limits_concurrency discard` с `GenerateStationHorizonJob` на `GenerateForDateJob`.

#### Deferred to Follow-Up Work

- Кабинетный `OwnedScreensController#destroy` по-прежнему не вызывает `EnqueueRegen`. Защита R1 закрывает FK; dirty leftover до следующего события чинит горизонт.
- Leftover current после удаления последнего экрана: skip `missing_portrait` сегодня не снимает старую current-строку. Это не closed-day и не miss. Чистка leftover вне этого плана; JSON вне объёма.
- `GenerateStationHorizonJob` по-прежнему discard-ит второй horizon той же станции и генерирует inline. Потерянный occupy во время этого inline-прохода не чинится здесь.
- Появление default template не ставит regen по флоту.
- Смена `station_id` экрана без смены часов и шаблона regen не ставит.
- Индикация `missing_portrait` на карточке станции.

### Sources

- `app/domain/playlists/generate_for_date.rb` — lock, skip, `insert_all!` joins
- `app/domain/playlists/enqueue_regen.rb` — единственная воронка `GenerateForDateJob`
- `app/jobs/playlists/generate_for_date_job.rb` и `generate_station_horizon_job.rb`
- `app/domain/fleet/destroy_screen.rb`, `app/models/screen.rb`, `app/controllers/owned_screens_controller.rb`
- `app/domain/playlists/package_snapshot.rb`, `package_from_playlists.rb`, `package_v3_from_playlists.rb`
- `app/controllers/admin/stations_controller.rb`, `app/controllers/admin/screens_controller.rb`
- `db/queue_schema.rb` — ready/claimed/blocked/scheduled/failed executions
- Solid Queue 1.7.2: семафор `limits_concurrency` закрыт с enqueue до конца perform

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Пересборка дня, не фильтр id.** Повтор покрывает всю locked-попытку: load, copy portrait, build, persist. Смена набора экранов, `InvalidForeignKey` или `RecordNotFound` откатывает транзакцию и повторяет полный `GenerateForDate`. Фильтр id оставил бы коммерцию отменённого sole-screen плана и stale fingerprint. После `InvalidForeignKey` та же PostgreSQL-транзакция уже aborted, чинить insert внутри неё нельзя. Потолок — 3 полных попытки; дальше исключение поднимается, job остаётся failed. `GenerateStationHorizonJob` получает ту же защиту, потому что зовёт генератор inline. Governs R1, R2, R3. `(session-settled: user-approved — chosen over fail-the-job: день должен пересобраться из remaining screens)`
- KTD2. **Дедуп waiting для всех путей; miss-читатели не follow-up-ят running.** Уникальность живёт в `EnqueueRegen`. Waiting — unfinished job в ready, scheduled или blocked. Failed не считается waiting. Событийные писатели (occupy/cancel/reschedule/destroy/`from_station` и аналоги) при claimed ставят follow-up, иначе occupy теряется: occupy не dirty-ит current. Miss-читатели при claimed follow-up не ставят. Проверка и `perform_later` сериализуются session advisory lock `874_204` на `ApplicationRecord`, как `PackageSnapshot` `874_203`: `pg_advisory_lock` / `ensure` `pg_advisory_unlock`. `pg_advisory_xact_lock` без транзакции вокруг check+enqueue не использовать. Ключ — process-stable signed int4, не `String#hash`. Не использовать namespace `874_201`/`874_202`/`874_203`. `limits_concurrency discard` и `block` отвергнуты по причинам выше. Governs R5, R6. `(session-settled: user-approved — chosen over unbounded enqueue: повторный poll не дублирует уже queued regen)`
- KTD3. **Eligibility как у генератора, skip enqueue.** `EnqueueRegen` не ставит job, если станция не генерируема по R9. Sentinel current отвергнут: он меняет miss-семантику и ломает спеку skip без строки. Глушение по «уже есть `broadcast_portrait`» отвергнуто: генератор копирует default template. Прогрев `PackageSnapshot` после skip проходит через тот же `EnqueueRegen` и больше не кормит цикл. Governs R9, R10, R12. `(session-settled: user-approved — chosen over enqueue-until-current: станция без портрета не штормит очередь)`
- KTD4. **Триггер выхода — miss при новой eligibility плюс create экрана.** Create экрана сегодня не ставит regen; страховкой был miss-poll. После KTD3 poll снова ставит job, как только R9 истинно. Дополнительно admin create после успешного `CopyTemplate` вызывает `from_screen`, чтобы карточка станции не ждала агента. Default template create флот не обходит. Governs R11.
- KTD5. **Дедуп доказывается на test adapter и одном Solid Queue примере.** Production смотрит Solid Queue executions и читает `arguments["arguments"]` сериализованного Active Job. Test читает `enqueued_jobs`. Development по умолчанию `:async` и не является целью проверки R5. Обязателен один пример: ready `GenerateForDateJob` в Solid Queue блокирует второй enqueue той же пары. Request/domain спеки на test adapter остаются обязательными. Governs R5.

### High-Level Technical Design

Очередь regen:

```mermaid
flowchart TB
  Miss[Miss reader or event] --> ER[EnqueueRegen]
  ER --> Elig{Station generatable?}
  Elig -->|no| Skip[No job]
  Elig -->|yes| Wait{Waiting, or miss-reader and claimed?}
  Wait -->|yes| Skip
  Wait -->|no| Enq[GenerateForDateJob]
  Enq --> Run[GenerateForDate]
  Run --> Warm[PackageSnapshot v2 and v3]
  Warm --> Miss
```

Гонка экрана:

```mermaid
flowchart TB
  Lock[StationDateLock] --> Load[Load screens portraits occupancy]
  Load --> Build[Build emissions]
  Build --> Same{Live screen ids still match?}
  Same -->|yes| Persist[Persist current and joins]
  Same -->|no| Retry[Rollback and full retry]
  Load -->|missing screen or FK| Retry
  Persist -->|FK| Retry
  Retry --> Cap{Attempts left?}
  Cap -->|yes| Lock
  Cap -->|no| Fail[Raise]
```

### Assumptions

- «Уже в очереди» для poll значит waiting или claimed: повторный miss не плодит задачи, пока generate идёт. Running follow-up остаётся у событийных писателей, иначе occupy во время генерации теряется.
- «Нет экранов с портретом» значит генератор не получит портрет даже через default template.
- «Первый подходящий экран» снова запускает генерацию через miss-читатель и admin create.
- AE11 плана снимка пакета сохраняется для генерируемой станции как «job должен стоять в очереди», не «каждый poll добавляет ещё один». Для негенерируемой станции AE11 не ставит job (R12).
- Leftover current после нуля экранов остаётся как сегодня.

### Implementation Constraints

- Не брать ScreenLock в `GenerateForDate`.
- Не генерировать Playlist inline на package GET.
- Не менять namespace существующих advisory lock.
- Очередь живёт в отдельной БД: waiting-проверка ходит через `SolidQueue::Record`, не через primary connection.
- Все miss-читатели идут через `EnqueueRegen`. Отдельный дедуп в контроллерах не нужен, если воронка одна.

### Sequencing

1. U1 — генератор переживает исчезновение экрана.
2. U2 — `EnqueueRegen` дедупит waiting и глушит негенерируемые станции.
3. U3 — miss-читатели, create экрана и спеки, которые сегодня ждут enqueue на станции без экранов.
4. U4 — обновить solution-док проекции.

---

## Implementation Units

### U1. Rebuild the day when a screen vanishes

- **Goal:** `GenerateForDate` переживает исчезновение экрана на любом шаге locked-попытки: remaining генерируемые экраны дают current, remaining skip даёт `missing_portrait`, FK не роняет job в пределах потолка.
- **Requirements:** R1, R2, R3, R4
- **Dependencies:** none
- **Files:**
  - `app/domain/playlists/generate_for_date.rb`
  - `spec/domain/playlists/generate_for_date_spec.rb`
  - `spec/jobs/playlists/generate_station_horizon_job_spec.rb`
- **Approach:**
  1. Повтор покрывает всю locked-попытку: load screens, `ensure_portraits!`, build, persist. Смена набора экранов, `InvalidForeignKey` или `RecordNotFound` на этих шагах откатывает транзакцию и повторяет полный `call`.
  2. Проверка id после `build_entries` допустима как ранний выход, не как единственный gate.
  3. Перед insert отбрасывать позиции без экранов нельзя как замену пересборки; после успешной пересборки таких позиций быть не должно.
  4. Skip `missing_portrait` не менять, в том числе когда гонка удалила последний генерируемый экран.
  5. Потолок попыток — KTD1.
- **Execution note:** сначала падающий спек гонки: удалить экран после чтения экранов и до insert, затем проверить remaining occupancy.
- **Patterns to follow:** текущий transaction + `StationDateLock`; не вызывать `Airtime::ScreenLock`.
- **Test scenarios:**
  - Covers AE1. Два экрана, план на удаляемом: mid-generate destroy этого экрана; current без его коммерции; ни одной join на удалённый id; исключения нет.
  - Экран без портрета удалили во время `ensure_portraits!` при живом default template и втором экране: job не падает, remaining path завершается без FK.
  - Повторное исчезновение экрана на второй попытке: третья собирает оставшийся набор либо поднимает после потолка.
  - Skip без портрета и без default template по-прежнему не пишет Playlist.
  - Экран без портрета при default template по-прежнему копирует шаблон и пишет current.
  - Closed-day persist с пустыми окнами по-прежнему пишет current с нулём позиций.
  - Fingerprint skip на неизменившемся наборе экранов по-прежнему не пишет новую версию.
  - Inline horizon job на станции с гонкой удаления не падает: достаточно, что он зовёт тот же `GenerateForDate`.
- **Verification:** гоночный спек зелёный; skip и fingerprint якоря не сдвинулись.

### U2. Deduplicate waiting regen and skip ungeneratable stations

- **Goal:** `EnqueueRegen` ставит не больше одной waiting задачи на station+date и не ставит job, если генератор всё равно skip-нет.
- **Requirements:** R5, R6, R8, R9, R10, R12
- **Dependencies:** none
- **Files:**
  - `app/domain/playlists/enqueue_regen.rb`
  - новый helper eligibility рядом с генератором, если проверка не должна жить копипастой в enqueue
  - `spec/domain/playlists/enqueue_regen_spec.rb`
  - Solid Queue matcher example, если не живёт в enqueue spec
  - `spec/domain/playlists/generate_for_date_spec.rb` только если eligibility вынесена в общий объект
- **Approach:**
  1. Eligibility совпадает с R9: есть экран с портретом, либо есть экран и default template.
  2. Негенерируемая станция: `call` / `from_*` не делают `perform_later`.
  3. Waiting: unfinished `GenerateForDateJob` той же пары в ready, scheduled или blocked. Failed не блокирует. Событийный enqueue при claimed ставит follow-up. Miss-читатель передаёт признак miss и при claimed/waiting не ставит job.
  4. Session lock `874_204` на `ApplicationRecord` на время проверки и enqueue, unlock в `ensure`. Ключ — signed int4 без `String#hash`.
  5. Test adapter: waiting = уже лежащие `enqueued_jobs` с теми же аргументами. Claimed/running задаётся seam helper.
  6. Горизонтный фильтр дат не менять.
  7. Один Solid Queue пример читает сериализованные `arguments["arguments"]`.
- **Patterns to follow:** `pairs.uniq` внутри одного вызова остаётся; `GenerateStationHorizonJob` concurrency не копировать на `GenerateForDateJob`.
- **Test scenarios:**
  - Два `EnqueueRegen.call` одной пары до выполнения job: `have_enqueued_job` ровно один раз.
  - Пока test adapter держит waiting job, второй `from_station` на ту же дату не добавляет job.
  - После `perform_now` waiting больше нет: следующий `from_station` снова ставит job.
  - Covers AE3 на уровне enqueue: helper помечает пару claimed/running; событийный `from_plan`/`from_station` ставит follow-up.
  - Miss-вызов `EnqueueRegen` при claimed той же пары follow-up не ставит.
  - Станция без экранов: `from_station` не ставит job.
  - Экран без портрета и без default template: не ставит.
  - Covers AE5. Экран без портрета, default template есть: ставит.
  - Один экран с портретом, второй без и без шаблона: ставит.
  - Closed-day сам по себе enqueue не проверяет; miss-читатели остаются в U3.
  - Failed job той же пары не глушит новый enqueue.
  - Solid Queue ready row с сериализованными аргументами блокирует второй production-path enqueue той же пары.
- **Verification:** enqueue-спеки показывают один waiting job и ноль job на негенерируемой станции.

### U3. Align miss readers, screen create, and contract specs

- **Goal:** все miss-читатели получают политику U2 без правок JSON; create экрана снова запускает генерацию; спеки, которые ждут enqueue на пустой станции, отражают R10–R12.
- **Requirements:** R5, R7, R8, R10, R11, R12
- **Dependencies:** U2
- **Files:**
  - `app/controllers/admin/screens_controller.rb`
  - `spec/domain/playlists/package_snapshot_spec.rb`
  - `spec/domain/playlists/package_from_playlists_spec.rb`
  - `spec/domain/playlists/package_v3_from_playlists_spec.rb`
  - `spec/requests/api/agent/v2/packages_spec.rb`
  - `spec/requests/api/agent/v3/packages_spec.rb`
  - `spec/requests/admin/stations_spec.rb`
  - `spec/requests/admin/station_packages_spec.rb`
  - `spec/requests/admin/screens_spec.rb`
  - `spec/jobs/playlists/generate_for_date_job_spec.rb`
- **Approach:**
  1. Контроллеры и snapshot продолжают звать `EnqueueRegen`. Miss-читатели помечают вызов как miss, чтобы claimed generate не получал follow-up. Eligibility в читателях не дублировать.
  2. После успешного admin create и `CopyTemplate` вызвать `from_screen`.
  3. Force regen на show идёт через `from_station` и подчиняется U2.
  4. Спека job проверяет, что после skip `missing_portrait` прогрев v2/v3 не ставит новый regen.
  5. Существующий v2/v3 miss-пример без экранов: пустые `entries`, job не ставится. Отдельный пример с генерируемым экраном по-прежнему ставит job.
  6. Admin show без экранов больше не ждёт job. Show генерируемой станции с дырой горизонта по-прежнему ставит.
  7. Повторный miss/304 генерируемой станции: пока первая задача waiting или claimed, второй enqueue не появляется. `at_least(:once)` на первом miss можно оставить, повторный запрос проверяет отсутствие второй задачи.
- **Test scenarios:**
  - Covers AE2. Два GET v2 package генерируемой станции без current: вторая задача той же даты не появляется, пока первая waiting или claimed.
  - Covers AE4. Негенерируемая станция: N GET и `GenerateForDateJob.perform_now` не наращивают очередь.
  - Covers AE6. Create экрана при default template ставит `GenerateForDateJob`.
  - Covers AE7. Closed-day current не ставит regen.
  - Covers AE8. Miss GET не вызывает `GenerateForDate`; `entries` пустые.
  - Admin package JSON miss генерируемой станции ставит job один раз на waiting.
  - Force regen негенерируемой станции не ставит job и по-прежнему отвечает `see_other`.
  - Snapshot validity/`304` генерируемой станции не плодит вторую waiting задачу.
  - Config GET по-прежнему не ставит regen.
- **Verification:** request и domain спеки miss-читателей зелёные; JSON miss не изменился.

### U4. Record the regen and persist contract

- **Goal:** solution-док проекции описывает waiting-дедуп, eligibility enqueue и пересборку remaining screens.
- **Requirements:** R1, R5, R9, R10
- **Dependencies:** U1, U2, U3
- **Files:**
  - `docs/solutions/architecture-patterns/playlist-as-airtime-projection.md`
- **Approach:** коротко зафиксировать: miss по-прежнему только enqueue у генерируемой станции; waiting-дедуп; skip enqueue если генератор не получит портрет; persist пересобирает день при исчезнувшем экране; ScreenLock в генераторе по-прежнему запрещён.
- **Test expectation:** none -- documentation only
- **Verification:** док не противоречит R1–R12 и не требует inline generate.

---

## Verification Contract

- Итерация: `docker compose exec -e RAILS_ENV=test web bundle exec rspec` по затронутому spec-файлу.
- Завершение: `docker compose exec -e RAILS_ENV=test web bin/ci`.
- Не запускать `bin/ci` и RSpec на хосте.
- Обязательные доказательства: AE1–AE8, повторный miss без второй waiting задачи, skip+warm без самоцикла, occupy/follow-up семантика U2.

## Definition of Done

- Все R1–R12 выполнены, AE1–AE8 покрыты спеками.
- `GenerateForDate` не берёт ScreenLock; GET не вызывает `GenerateForDate`.
- JSON пакета v2/v3 и config не изменены.
- `bin/ci` в контейнере `web` зелёный.
- Мёртвый экспериментальный код дедупа и брошенные helper-ветки убраны из diff.

---

## System-Wide Impact

- **Agent package:** тело miss прежнее; меняется только кратность enqueue.
- **Admin:** show и force regen больше не кормят очередь негенерируемой станции.
- **Queue:** `default` FIFO перестаёт заполняться дублями одной пары; recurring снова доходят до worker после штатной нагрузки, без отдельной очереди в этом плане.
- **Cabinet destroy:** FK закрыт генератором; regen после кабинетного destroy по-прежнему отложен до другого события или горизонта.

## Risks & Dependencies

- Гонка check-then-enqueue без lock `874_204` снова плодит дубли под параллельными Puma threads.
- Слишком широкий дедуп (claimed для событийного enqueue или failed как waiting) либо теряет occupy, либо глушит regen после ошибки. Miss-poll во время claimed не должен плодить follow-up.
- Eligibility без default template остановит обычные станции, которые generate собирает через `CopyTemplate`.
- Потолок retry держит worker: 3 полных генерации дня на большой станции допустимы; бесконечный retry нет.
- Test adapter не исполняет Solid Queue discard. Если дедуп спрятать только в `limits_concurrency`, CI его не увидит.

## Documentation / Operational Notes

- После выкладки этот план сам очередь не чистит. Если на проде снова накопились дубли, это отдельная ops-задача.
- `playlist-as-airtime-projection.md` обновляется в U4.

## Sources & Research

- Инцидент: FK `playlist_item_screens.screen_id` при исчезнувшем экране; миллионы `GenerateForDateJob` при miss без current.
- `GenerateForDate` читает экраны один раз и пишет joins из emissions.
- `DestroyScreen` не берёт `874_202`.
- `PackageSnapshot#call` и `#validity`, live v2/v3 builders и admin show ставят regen на miss.
- `GenerateForDateJob` после любого исхода греет оба снимка.
- Solid Queue: discard действует, пока семафор закрыт, включая время perform.
- Repo uniqueness сегодня: только `pairs.uniq` внутри одного `EnqueueRegen.call` и `limits_concurrency` на horizon job.
