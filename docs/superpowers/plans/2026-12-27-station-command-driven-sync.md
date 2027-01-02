# Station Command-Driven Sync — Hub Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Хаб перестаёт рассчитывать на минутный poll package/config/telemetry/play_events: станция только читает очередь команд, а хаб ставит `report_telemetry`, `sync_package` и `flush_play_events` по событиям и ночной глобальной очереди.

**Architecture:** Новые типы — станционные команды рядом с `fetch_screens`. Выдача идёт через `Agent::Commands::EnqueueStation` с дедупом pending. Дневной `sync_package` ставится только после persist сегодняшнего Playlist внутри открытого окна локации. Ночной обмен сериализует `Agent::NightSync`. Каждый `/api/agent` запрос пишет `duration_ms`.

**Tech Stack:** Rails 8.1, PostgreSQL, Solid Queue, RSpec, FactoryBot, Docker Compose.

**Spec:** `docs/superpowers/specs/2026-12-26-station-command-driven-sync-design.md`

**Repos:** этот план — только `mediateca-broadcast`. Станция: `mediateca-station/docs/superpowers/plans/2026-12-27-station-command-driven-sync.md`. Выкатывать вместе.

## Global Constraints

- `GET /api/agent/v1/package` остаётся overlapping-plan JSON. Не добавлять `schema_version`.
- `GET /api/agent/v2/package` и `GET /api/agent/v3/package` не меняют тело, ETag и семантику.
- Play events остаются `POST /api/agent/v1/play_events`.
- Рабочие часы станции = `locations.operating_hours` в `locations.time_zone`.
- Внутри открытого окна — рабочие часы. Пауза между окнами одного дня — тишина, не ночь.
- Ночь начинается в момент закрытия последнего окна локального дня. День без окон — ночь с 00:00 зоны локации.
- Локация без `operating_hours_configured?` не ставит ночной sync; дневной `sync_package` после regen тоже не ставится (нет открытого окна).
- Повтор той же pending станционной команды не создаётся.
- Ночная очередь глобальная: одна станция на весь хаб. Таймаут 15 минут. Timeout не удаляет pending-команды.
- Дневные `report_telemetry` и сегодняшний `sync_package` не ждут ночную очередь.
- Не держать `ScreenLock` и не вызывать `GenerateForDate` внутри package GET.
- Тесты только в Docker: `docker compose exec -e RAILS_ENV=test web bundle exec rspec …`. Финиш: `docker compose exec -e RAILS_ENV=test web bin/ci`.
- В одном примере RSpec не больше 8 `expect`.
- Ransack allowlist: новое поле `stations.last_command_poll_at` добавить в `Station.ransackable_attributes`.

## File map

| Path | Responsibility |
| --- | --- |
| `db/migrate/20261227010000_add_pending_station_sync_command_indexes.rb` | Unique pending на новые типы. |
| `db/migrate/20261227010100_add_last_command_poll_at_to_stations.rb` | Liveness poll. |
| `db/migrate/20261227010200_create_station_night_syncs.rb` | Глобальная ночная очередь. |
| `app/models/agent_command.rb` | Новые `STATION_TYPES`. |
| `app/models/station.rb` | `has_many :night_syncs`, ransack. |
| `app/models/station_night_sync.rb` | Статусы queued/in_flight/done. |
| `app/models/location/operating_hours.rb` | `open_at?`, `night_started?`. |
| `app/domain/agent/commands/enqueue_station.rb` | Дедуп-выдача станционной команды + лог. |
| `app/domain/agent/commands/fetch_screens.rb` | Без изменений контракта. |
| `app/domain/agent/config_builder.rb` | `time_zone`, `operating_hours`. |
| `app/domain/agent/night_sync.rb` | Постановка, выдача головы, ack, timeout. |
| `app/domain/playlists/generate_for_date.rb` | После persist сегодня — дневной sync. |
| `app/jobs/agent/night_sync_tick_job.rb` | Раз в минуту: enqueue закрывшихся + tick очереди. |
| `app/controllers/api/agent/v1/base_controller.rb` | Лог duration + `last_command_poll_at`. |
| `app/controllers/api/agent/uploads_controller.rb` | Тот же лог duration. |
| `app/controllers/admin/stations_controller.rb` | `show` ставит `report_telemetry`. |
| `app/helpers/admin_helper.rb` | Stale по poll, не по telemetry interval. |
| `config/recurring.yml` | `agent_night_sync_tick` каждую минуту. |
| `spec/domain/agent/commands/enqueue_station_spec.rb` | Дедуп и лог. |
| `spec/domain/agent/night_sync_spec.rb` | Очередь, ack, timeout. |
| `spec/domain/playlists/generate_for_date_sync_command_spec.rb` | Сегодня vs завтра, окно. |
| `spec/requests/api/agent/request_log_spec.rb` | `duration_ms`. |

---

### Task 1: Station command types and pending uniqueness

**Files:**
- Modify: `app/models/agent_command.rb`
- Modify: `spec/models/agent_command_spec.rb`
- Modify: `spec/factories/agent_commands.rb`
- Create: `db/migrate/20261227010000_add_pending_station_sync_command_indexes.rb`

**Interfaces:**
- Produces: `AgentCommand::STATION_TYPES == %w[fetch_screens report_telemetry sync_package flush_play_events]`
- Produces: pending unique index per `(station_id, command_type)` for the three new types

- [ ] **Step 1: Write the failing model spec**

In `spec/models/agent_command_spec.rb` replace the station-types expectation:

```ruby
it "separates screen and station commands" do
  expect(described_class::SCREEN_TYPES).not_to include("fetch_screens")
  expect(described_class::STATION_TYPES).to eq(
    %w[fetch_screens report_telemetry sync_package flush_play_events]
  )
  expect(described_class::TYPES).to contain_exactly(
    *described_class::SCREEN_TYPES,
    *described_class::STATION_TYPES
  )
end
```

Add:

```ruby
it "allows report_telemetry without a screen" do
  expect(build(:agent_command, :report_telemetry)).to be_valid
end

it "allows only one pending sync_package per station" do
  station = create(:station)
  create(:agent_command, :sync_package, station: station)

  expect do
    create(:agent_command, :sync_package, station: station)
  end.to raise_error(ActiveRecord::RecordNotUnique)
end
```

Add factory traits:

```ruby
trait :report_telemetry do
  command_type { "report_telemetry" }
  screen { nil }
  params { {} }
end

trait :sync_package do
  command_type { "sync_package" }
  screen { nil }
  params { {} }
end

trait :flush_play_events do
  command_type { "flush_play_events" }
  screen { nil }
  params { {} }
end
```

- [ ] **Step 2: Run spec to verify it fails**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/models/agent_command_spec.rb`

Expected: FAIL, `STATION_TYPES` still `%w[fetch_screens]`.

- [ ] **Step 3: Migration, model, factory**

```ruby
class AddPendingStationSyncCommandIndexes < ActiveRecord::Migration[8.1]
  def change
    %w[report_telemetry sync_package flush_play_events].each do |type|
      add_index :agent_commands, :station_id,
        unique: true,
        where: "status = 'pending' AND command_type = '#{type}'",
        name: "index_agent_commands_on_pending_#{type}"
    end
  end
end
```

In `AgentCommand`:

```ruby
STATION_TYPES = %w[fetch_screens report_telemetry sync_package flush_play_events].freeze
```

Update `screen_matches_command_scope` so every `STATION_TYPES` entry forbids a screen, same as `fetch_screens`:

```ruby
def screen_matches_command_scope
  if AgentCommand::STATION_TYPES.include?(command_type)
    return errors.add(:screen, :invalid) if screen.present?

    return
  end
  return errors.add(:screen, :blank) if screen.blank?
  return if station.present? && screen.station_id == station_id

  errors.add(:screen, :invalid)
end
```

- [ ] **Step 4: Migrate and pass the spec**

Run:

```bash
docker compose exec -e RAILS_ENV=test web bin/rails db:migrate
docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/models/agent_command_spec.rb
```

Expected: PASS. Commit schema.rb with the migration.

- [ ] **Step 5: Commit**

```bash
git add app/models/agent_command.rb spec/models/agent_command_spec.rb spec/factories/agent_commands.rb db/migrate/20261227010000_add_pending_station_sync_command_indexes.rb db/schema.rb
git commit -m "Allow station telemetry, package, and play-event commands"
```

---

### Task 2: EnqueueStation with pending dedup and issue log

**Files:**
- Create: `app/domain/agent/commands/enqueue_station.rb`
- Create: `spec/domain/agent/commands/enqueue_station_spec.rb`

**Interfaces:**
- Consumes: `AgentCommand::STATION_TYPES` from Task 1
- Produces: `Agent::Commands::EnqueueStation.call(station:, type:) -> AgentCommand`
- Produces: log line `agent_command_issued station_id=… command_id=… command_type=… issued_at=…`

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Agent::Commands::EnqueueStation do
  let(:station) { create(:station) }

  it "creates a pending station command" do
    command = described_class.call(station: station, type: "sync_package")

    expect(command).to be_pending
    expect(command.command_type).to eq("sync_package")
    expect(command.screen).to be_nil
  end

  it "returns the existing pending command of the same type" do
    first = described_class.call(station: station, type: "report_telemetry")
    second = described_class.call(station: station, type: "report_telemetry")

    expect(second.id).to eq(first.id)
    expect(station.agent_commands.pending.where(command_type: "report_telemetry").count).to eq(1)
  end

  it "rejects a screen command type" do
    expect do
      described_class.call(station: station, type: "restart_stream")
    end.to raise_error(ArgumentError)
  end
end
```

- [ ] **Step 2: Run spec to verify it fails**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/agent/commands/enqueue_station_spec.rb`

Expected: FAIL, uninitialized constant `EnqueueStation`.

- [ ] **Step 3: Implement EnqueueStation**

```ruby
# frozen_string_literal: true

module Agent
  module Commands
    class EnqueueStation < BaseService
      def initialize(station:, type:)
        @station = station
        @type = type.to_s
      end

      def call
        raise ArgumentError, "unknown_station_type" unless AgentCommand::STATION_TYPES.include?(type)

        existing = pending
        return existing if existing

        create_command
      rescue ActiveRecord::RecordNotUnique
        pending!
      end

      private

      attr_reader :station, :type

      def pending
        station.agent_commands.pending.find_by(command_type: type)
      end

      def pending!
        station.agent_commands.pending.find_by!(command_type: type)
      end

      def create_command
        command = AgentCommand.transaction(requires_new: true) do
          station.agent_commands.create!(
            screen: nil,
            public_id: "cmd_#{SecureRandom.uuid}",
            command_type: type,
            params: {},
            issued_at: Time.current,
            status: "pending"
          )
        end
        Rails.logger.info(
          "agent_command_issued station_id=#{station.id} command_id=#{command.public_id} " \
          "command_type=#{command.command_type} issued_at=#{command.issued_at.utc.iso8601}"
        )
        command
      end
    end
  end
end
```

- [ ] **Step 4: Run spec to verify it passes**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/agent/commands/enqueue_station_spec.rb`

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/domain/agent/commands/enqueue_station.rb spec/domain/agent/commands/enqueue_station_spec.rb
git commit -m "Enqueue unique pending station sync commands"
```

---

### Task 3: Location open/night helpers

**Files:**
- Modify: `app/models/location/operating_hours.rb`
- Create: `spec/models/location/operating_hours_open_spec.rb`

**Interfaces:**
- Produces: `Location::OperatingHours.open_at?(hours, time, time_zone) -> Boolean`
- Produces: `Location::OperatingHours.night_started?(hours, time, time_zone) -> Boolean`
- `open_at?` true only inside a window of the local day
- `night_started?` false when hours are blank; true on a local day with no windows; true at or after last window `end`

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Location::OperatingHours do
  let(:hours) { { "mon" => [ { "start" => "09:00", "end" => "18:00" } ] } }
  let(:zone) { "UTC" }

  it "is open inside the Monday window" do
    now = Time.utc(2026, 12, 28, 10, 0, 0) # Monday
    expect(described_class.open_at?(hours, now, zone)).to be(true)
  end

  it "is closed in a gap and after the last window" do
    split = { "mon" => [
      { "start" => "09:00", "end" => "13:00" },
      { "start" => "14:00", "end" => "18:00" }
    ] }
    gap = Time.utc(2026, 12, 28, 13, 30, 0)
    expect(described_class.open_at?(split, gap, zone)).to be(false)
    expect(described_class.night_started?(split, gap, zone)).to be(false)
  end

  it "starts night at the last window close" do
    now = Time.utc(2026, 12, 28, 18, 0, 0)
    expect(described_class.night_started?(hours, now, zone)).to be(true)
  end

  it "treats a day with no windows as night from midnight" do
    sunday = Time.utc(2026, 12, 27, 0, 0, 0)
    expect(described_class.night_started?(hours, sunday, zone)).to be(true)
  end

  it "does not start night when hours are not configured" do
    expect(described_class.night_started?({}, Time.utc(2026, 12, 28, 23, 0, 0), zone)).to be(false)
  end
end
```

- [ ] **Step 2: Run spec to verify it fails**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/models/location/operating_hours_open_spec.rb`

Expected: FAIL, `open_at?` missing.

- [ ] **Step 3: Implement helpers on `Location::OperatingHours`**

```ruby
def self.open_at?(hours, time, time_zone)
  zone = time_zone.is_a?(ActiveSupport::TimeZone) ? time_zone : Time.find_zone!(time_zone)
  local = time.in_time_zone(zone)
  day_windows(hours, local.to_date).any? do |window|
    start_at = local_wall_clock(zone, local.to_date, window[:start])
    end_at = local_wall_clock(zone, local.to_date, window[:end])
    start_at && end_at && local >= start_at && local < end_at
  end
end

def self.night_started?(hours, time, time_zone)
  hash = hours.is_a?(Hash) ? hours : {}
  return false if DAY_KEYS.none? { |day| Array(hash[day] || hash[day.to_sym]).any? }

  zone = time_zone.is_a?(ActiveSupport::TimeZone) ? time_zone : Time.find_zone!(time_zone)
  local = time.in_time_zone(zone)
  bounds = day_bounds(hash, local.to_date, zone)
  return true if bounds.nil?

  local >= bounds[:close]
end
```

- [ ] **Step 4: Run spec to verify it passes**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/models/location/operating_hours_open_spec.rb`

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/models/location/operating_hours.rb spec/models/location/operating_hours_open_spec.rb
git commit -m "Detect location open windows and night start"
```

---

### Task 4: Config exposes location clock

**Files:**
- Modify: `app/domain/agent/config_builder.rb`
- Modify: `spec/domain/agent/config_builder_spec.rb`
- Modify: `spec/requests/api/agent/v1/configs_spec.rb`

**Interfaces:**
- Produces: config JSON keys `time_zone` (IANA string) and `operating_hours` (location JSONB hash)
- Existing keys stay

- [ ] **Step 1: Extend the exact-hash specs**

In `spec/domain/agent/config_builder_spec.rb` first example, add to the expected hash:

```ruby
time_zone: station.location.time_zone,
operating_hours: station.location.operating_hours,
```

In `spec/requests/api/agent/v1/configs_spec.rb` first example, add:

```ruby
'time_zone' => station.location.time_zone,
'operating_hours' => station.location.operating_hours,
```

- [ ] **Step 2: Run specs to verify they fail**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/agent/config_builder_spec.rb spec/requests/api/agent/v1/configs_spec.rb`

Expected: FAIL, extra/missing keys.

- [ ] **Step 3: Add fields in `build_payload`**

```ruby
payload = {
  station_id: station.id,
  offline_cache_hours: station.offline_cache_hours,
  time_zone: station.location.time_zone,
  operating_hours: station.location.operating_hours,
  screens: station.screens.order(:id).map { |screen| screen_payload(screen, ports_by_screen_id) }
}
```

`Agent::ConfigBuilder` must `includes(:location)` or rely on `station.location` already loaded. In `initialize`, keep `@station = station`. Callers that N+1 should preload; admin show already loads location.

- [ ] **Step 4: Pass specs**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/agent/config_builder_spec.rb spec/requests/api/agent/v1/configs_spec.rb`

Expected: PASS. Fix any other exact config equality examples the suite reports.

- [ ] **Step 5: Commit**

```bash
git add app/domain/agent/config_builder.rb spec/domain/agent/config_builder_spec.rb spec/requests/api/agent/v1/configs_spec.rb
git commit -m "Expose location time zone and hours in agent config"
```

---

### Task 5: Agent request logs and command-poll liveness

**Files:**
- Create: `db/migrate/20261227010100_add_last_command_poll_at_to_stations.rb`
- Modify: `app/models/station.rb`
- Modify: `app/controllers/api/agent/v1/base_controller.rb`
- Modify: `app/controllers/api/agent/uploads_controller.rb`
- Modify: `app/helpers/admin_helper.rb`
- Modify: `app/views/admin/stations/show.html.erb`
- Create: `spec/requests/api/agent/request_log_spec.rb`
- Modify: `spec/helpers/admin_helper_spec.rb`
- Modify: `spec/requests/admin/stations_spec.rb`

**Interfaces:**
- Produces: `stations.last_command_poll_at`
- Produces: log `agent_request station_id=… method=… path=… status=… duration_ms=…`
- `admin_telemetry_stale?` stays for snapshot age; add `admin_station_poll_stale?(last_command_poll_at, now:)` true when blank or older than 180 seconds

- [ ] **Step 1: Write failing request log spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Agent request logging", type: :request do
  it "logs duration for GET commands and stamps last_command_poll_at" do
    token = SecureRandom.hex(16)
    station = create(:station)
    station.assign_agent_token!(token)
    logged = []
    allow(Rails.logger).to receive(:info) { |msg| logged << msg.to_s }

    get "/api/agent/v1/commands", headers: agent_authorization_headers(token)

    expect(response).to have_http_status(:ok)
    expect(station.reload.last_command_poll_at).to be_present
    expect(logged.join).to include("agent_request")
    expect(logged.join).to include("duration_ms=")
    expect(logged.join).to include("path=/api/agent/v1/commands")
  end
end
```

- [ ] **Step 2: Run spec to verify it fails**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/requests/api/agent/request_log_spec.rb`

Expected: FAIL, missing column or log.

- [ ] **Step 3: Migration and instrumentation**

```ruby
class AddLastCommandPollAtToStations < ActiveRecord::Migration[8.1]
  def change
    add_column :stations, :last_command_poll_at, :datetime
  end
end
```

Add `last_command_poll_at` to `Station.ransackable_attributes`.

In `Api::Agent::V1::BaseController`:

```ruby
around_action :log_agent_request

def log_agent_request
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  yield
ensure
  duration_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
  station_id = current_station&.id
  if current_station && request.path == "/api/agent/v1/commands"
    current_station.update_columns(last_command_poll_at: Time.current)
  end
  Rails.logger.info(
    "agent_request station_id=#{station_id} method=#{request.request_method} " \
    "path=#{request.path} status=#{response.status} duration_ms=#{duration_ms}"
  )
end
```

`v2`/`v3` package controllers inherit `V1::BaseController`, so they pick this up. `authenticate_station!` runs as `before_action` before the action; `around_action` wraps the full stack including auth. On 401 `current_station` is nil — still log `station_id=` empty and duration.

UploadsController is not a subclass. Duplicate a small around log there; resolve station via `command.station_id` after find, or log without station if token invalid.

Helper:

```ruby
def admin_station_poll_stale?(last_command_poll_at, now: Time.current)
  return true if last_command_poll_at.blank?

  last_command_poll_at < (now - 180.seconds)
end
```

On station show, keep telemetry snapshot age for the snapshot itself. Add a poll-stale hint using `admin_station_poll_stale?(@station.last_command_poll_at)`. Update helper spec for 179/181 seconds. Update admin stations spec if it asserted only telemetry interval stale.

- [ ] **Step 4: Migrate and pass specs**

```bash
docker compose exec -e RAILS_ENV=test web bin/rails db:migrate
docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/requests/api/agent/request_log_spec.rb spec/helpers/admin_helper_spec.rb spec/requests/admin/stations_spec.rb
```

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add db/migrate/20261227010100_add_last_command_poll_at_to_stations.rb db/schema.rb app/models/station.rb app/controllers/api/agent/v1/base_controller.rb app/controllers/api/agent/uploads_controller.rb app/helpers/admin_helper.rb app/views/admin/stations/show.html.erb spec/requests/api/agent/request_log_spec.rb spec/helpers/admin_helper_spec.rb spec/requests/admin/stations_spec.rb
git commit -m "Log agent API duration and station command polls"
```

---

### Task 6: Station show enqueues report_telemetry

**Files:**
- Modify: `app/controllers/admin/stations_controller.rb`
- Modify: `spec/requests/admin/stations_spec.rb`

**Interfaces:**
- Consumes: `Agent::Commands::EnqueueStation.call(station:, type: "report_telemetry")`
- Opening show twice while pending does not create a second command

- [ ] **Step 1: Write the failing request spec**

```ruby
it "enqueues one pending report_telemetry when the station page opens" do
  station = create(:station, location: location)

  get admin_station_path(station)
  get admin_station_path(station)

  commands = station.agent_commands.pending.where(command_type: "report_telemetry")
  expect(response).to have_http_status(:ok)
  expect(commands.count).to eq(1)
end
```

- [ ] **Step 2: Run spec to verify it fails**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/requests/admin/stations_spec.rb -e "enqueues one pending report_telemetry"`

Expected: FAIL, count 0.

- [ ] **Step 3: Enqueue in `show`**

```ruby
def show
  @station = Station.includes(:location, screens: :broadcast_portrait).find(params[:id])
  @screens = @station.screens.sort_by { |screen| [ screen.name.downcase, screen.id ] }
  @playlist_date = playlist_date_for(@station)
  @telemetry = @station.telemetry_snapshot
  @screen_telemetry = @station.screen_telemetry_snapshots.includes(:screen).order(:screen_id)
  enqueue_missing_horizon_playlists(@station)
  Agent::Commands::EnqueueStation.call(station: @station, type: "report_telemetry")
  @agent_config = Agent::ConfigBuilder.call(station: @station)
end
```

- [ ] **Step 4: Pass the spec**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/requests/admin/stations_spec.rb`

Expected: PASS. Other show examples still 200.

- [ ] **Step 5: Commit**

```bash
git add app/controllers/admin/stations_controller.rb spec/requests/admin/stations_spec.rb
git commit -m "Request station telemetry when the admin page opens"
```

---

### Task 7: Daytime sync_package after today's playlist persist

**Files:**
- Modify: `app/domain/playlists/generate_for_date.rb`
- Create: `spec/domain/playlists/generate_for_date_sync_command_spec.rb`

**Interfaces:**
- Consumes: `Location::OperatingHours.open_at?`, `Agent::Commands::EnqueueStation`
- After persist of a new current playlist for **today** in location TZ, if `open_at?`, enqueue `sync_package`
- Fingerprint skip does not enqueue
- Tomorrow persist does not enqueue
- Outside open window does not enqueue

- [ ] **Step 1: Write the failing spec**

Use existing playlist generation factories from `spec/domain/playlists/generate_for_date_spec.rb` (copy the minimal station+screen+portrait setup that file uses). Freeze time inside Monday 10:00 UTC. Give the location Monday 09:00–18:00.

```ruby
it "enqueues sync_package when today's playlist is persisted in an open window" do
  # setup station whose location is open now
  expect do
    Playlists::GenerateForDate.call(station: station, for_date: today)
  end.to change { station.agent_commands.pending.where(command_type: "sync_package").count }.from(0).to(1)
end

it "does not enqueue when the fingerprint is unchanged" do
  Playlists::GenerateForDate.call(station: station, for_date: today)
  station.agent_commands.update_all(status: "acked", finished_at: Time.current)

  expect do
    Playlists::GenerateForDate.call(station: station, for_date: today)
  end.not_to change { station.agent_commands.where(command_type: "sync_package").count }
end

it "does not enqueue for tomorrow" do
  expect do
    Playlists::GenerateForDate.call(station: station, for_date: today + 1)
  end.not_to change { station.agent_commands.pending.where(command_type: "sync_package").count }
end
```

Keep each example ≤ 8 expects. Manual `regenerate_playlists` goes through the same `GenerateForDate` path via jobs — covering GenerateForDate covers the button.

- [ ] **Step 2: Run spec to verify it fails**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/playlists/generate_for_date_sync_command_spec.rb`

Expected: FAIL, no command created.

- [ ] **Step 3: Hook persist**

In `GenerateForDate#call`, after `playlist = persist(...)`:

```ruby
enqueue_today_sync!(playlist)
Result.new(playlist: playlist, warnings: warnings.uniq, skipped: nil)
```

```ruby
def enqueue_today_sync!(playlist)
  location = station.location
  today = Time.current.in_time_zone(location.time_zone).to_date
  return unless playlist.for_date == today
  return unless Location::OperatingHours.open_at?(
    location.operating_hours, Time.current, location.time_zone
  )

  Agent::Commands::EnqueueStation.call(station: station, type: "sync_package")
end
```

Call this only on the persist path, not on the fingerprint-skip return.

`GenerateForDateJob` already calls `GenerateForDate.call` then snapshot; no extra hook in the job.

- [ ] **Step 4: Pass spec and existing generate specs**

```bash
docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/playlists/generate_for_date_sync_command_spec.rb spec/domain/playlists/generate_for_date_spec.rb
```

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/domain/playlists/generate_for_date.rb spec/domain/playlists/generate_for_date_sync_command_spec.rb
git commit -m "Enqueue package sync when today's playlist changes in hours"
```

---

### Task 8: Global night sync queue

**Files:**
- Create: `db/migrate/20261227010200_create_station_night_syncs.rb`
- Create: `app/models/station_night_sync.rb`
- Modify: `app/models/station.rb`
- Create: `app/domain/agent/night_sync.rb`
- Create: `app/jobs/agent/night_sync_tick_job.rb`
- Modify: `config/recurring.yml`
- Create: `spec/domain/agent/night_sync_spec.rb`

**Interfaces:**
- Produces: `StationNightSync` statuses `queued`, `in_flight`, `done`
- Unique `[station_id, local_date]`
- `Agent::NightSync.enqueue_closed_stations!(now: Time.current)`
- `Agent::NightSync.tick!(now: Time.current)` issues at most one in-flight station
- Night commands: `flush_play_events` and `sync_package`
- Advance when both acked or `issued_at <= now - 15.minutes`
- Timeout does not ack/delete pending commands

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Agent::NightSync do
  include ActiveSupport::Testing::TimeHelpers

  let(:hours) { { "mon" => [ { "start" => "09:00", "end" => "18:00" } ] } }

  it "enqueues both stations after close but issues only the first" do
    location = create(:location, time_zone: "UTC", operating_hours: hours)
    first = create(:station, location: location, name: "A")
    second = create(:station, location: location, name: "B")

    travel_to(Time.utc(2026, 12, 28, 18, 0, 0)) do
      described_class.enqueue_closed_stations!
      described_class.tick!
    end

    expect(first.agent_commands.pending.pluck(:command_type)).to contain_exactly(
      "flush_play_events", "sync_package"
    )
    expect(second.agent_commands.pending).to be_empty
    expect(StationNightSync.in_flight.count).to eq(1)
  end

  it "starts the next station after both commands ack" do
    location = create(:location, time_zone: "UTC", operating_hours: hours)
    first = create(:station, location: location, name: "A")
    second = create(:station, location: location, name: "B")

    travel_to(Time.utc(2026, 12, 28, 18, 0, 0)) do
      described_class.enqueue_closed_stations!
      described_class.tick!
      first.agent_commands.pending.find_each { |command| command.update!(status: "acked", finished_at: Time.current) }
      described_class.tick!
    end

    expect(second.agent_commands.pending.pluck(:command_type)).to contain_exactly(
      "flush_play_events", "sync_package"
    )
  end

  it "advances after 15 minutes even if commands stay pending" do
    location = create(:location, time_zone: "UTC", operating_hours: hours)
    first = create(:station, location: location, name: "A")
    second = create(:station, location: location, name: "B")

    travel_to(Time.utc(2026, 12, 28, 18, 0, 0)) do
      described_class.enqueue_closed_stations!
      described_class.tick!
    end
    travel_to(Time.utc(2026, 12, 28, 18, 15, 0)) { described_class.tick! }

    expect(first.agent_commands.pending.count).to eq(2)
    expect(second.agent_commands.pending.count).to eq(2)
  end
end
```

Split examples if any exceeds 8 expects.

- [ ] **Step 2: Run spec to verify it fails**

Run: `docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/agent/night_sync_spec.rb`

Expected: FAIL, missing constant.

- [ ] **Step 3: Schema and worker**

```ruby
class CreateStationNightSyncs < ActiveRecord::Migration[8.1]
  def change
    create_table :station_night_syncs do |t|
      t.references :station, null: false, foreign_key: true
      t.date :local_date, null: false
      t.string :status, null: false, default: "queued"
      t.datetime :issued_at
      t.timestamps
    end
    add_index :station_night_syncs, [ :station_id, :local_date ], unique: true
    add_index :station_night_syncs, :status
  end
end
```

Model:

```ruby
class StationNightSync < ApplicationRecord
  belongs_to :station
  enum :status, { queued: "queued", in_flight: "in_flight", done: "done" }, validate: true
  scope :in_flight, -> { where(status: "in_flight") }
end
```

`Station`: `has_many :night_syncs, class_name: "StationNightSync", dependent: :destroy`

`Agent::NightSync`:

```ruby
TIMEOUT = 15.minutes
NIGHT_TYPES = %w[flush_play_events sync_package].freeze

def self.enqueue_closed_stations!(now: Time.current)
  Location.find_each do |location|
    next unless location.operating_hours_configured?
    next unless Location::OperatingHours.night_started?(location.operating_hours, now, location.time_zone)

    local_date = now.in_time_zone(location.time_zone).to_date
    location.stations.find_each do |station|
      StationNightSync.find_or_create_by!(station: station, local_date: local_date) do |row|
        row.status = "queued"
      end
    end
  end
end

def self.tick!(now: Time.current)
  StationNightSync.transaction do
    current = StationNightSync.in_flight.lock.first
    finish_if_ready!(current, now) if current
    return if StationNightSync.in_flight.exists?

    nxt = StationNightSync.queued.order(:id).lock.first
    start!(nxt, now) if nxt
  end
end
```

`finish_if_ready!`: done if both night commands for that station are acked **or** timeout. `start!`: enqueue both types, set `in_flight` and `issued_at`.

Use a transaction-scoped advisory lock, namespace e.g. `874_203`, so two ticks cannot issue two heads.

Job:

```ruby
module Agent
  class NightSyncTickJob < ApplicationJob
    queue_as :default

    def perform
      NightSync.enqueue_closed_stations!
      NightSync.tick!
    end
  end
end
```

`config/recurring.yml` under `production:`:

```yaml
  agent_night_sync_tick:
    class: Agent::NightSyncTickJob
    queue: default
    schedule: every minute
```

Also run this job in development if the app already runs recurring only in production — keep the same pattern as other jobs: production recurring is enough; specs call the service directly.

Skip stations whose location hours are not configured.

A closed Sunday (`night_started?` true from 00:00) enqueues that local date.

- [ ] **Step 4: Migrate and pass spec**

```bash
docker compose exec -e RAILS_ENV=test web bin/rails db:migrate
docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/domain/agent/night_sync_spec.rb
```

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add db/migrate/20261227010200_create_station_night_syncs.rb db/schema.rb app/models/station_night_sync.rb app/models/station.rb app/domain/agent/night_sync.rb app/jobs/agent/night_sync_tick_job.rb config/recurring.yml spec/domain/agent/night_sync_spec.rb
git commit -m "Serialize nightly station play-event and package sync"
```

---

### Task 9: Contract freeze and CI

**Files:**
- Modify: existing package/play_events specs only if they fail because of log side effects
- No package JSON changes

- [ ] **Step 1: Run frozen contract specs**

```bash
docker compose exec -e RAILS_ENV=test web bundle exec rspec spec/requests/api/agent
```

Expected: PASS. If a spec stubs `Rails.logger` too narrowly, allow extra `info` lines.

- [ ] **Step 2: Run full CI in the web container**

```bash
docker compose exec -e RAILS_ENV=test web bin/ci
```

Expected: RuboCop, RSpec, audits, Brakeman green.

- [ ] **Step 3: Commit any CI fixes**

```bash
git add -u
git commit -m "Fix command-driven sync regressions from CI"
```

Skip this commit if the tree is clean.

---

## Spec coverage

| Spec requirement | Task |
| --- | --- |
| New station command types, dedup | 1, 2 |
| Issue log | 2 |
| Location hours helpers | 3 |
| Config time_zone + operating_hours | 4 |
| Request duration log, poll liveness | 5 |
| Show → report_telemetry | 6 |
| Today regen → sync_package in open window | 7 |
| Night global queue, 15 min, no delete on timeout | 8 |
| Frozen package / play_events | 9 |
| Hours not configured → no night enqueue | 8 |

## Execution

Implement hub Tasks 1–9 on `cursor/station-command-driven-sync-ce6c` in `mediateca-broadcast`. Station plan runs on the matching branch in `mediateca-station`. Do not change frozen package endpoints.
