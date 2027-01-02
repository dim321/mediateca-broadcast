# Station command-driven sync — design

Date: 2026-12-26

Repos: `mediateca-broadcast` (hub) and `mediateca-station` (agent).

## What this is

The station stops polling the hub for package, config, telemetry, and play
events on its own clock during and outside location operating hours. The only
automatic hub call is `GET /api/agent/v1/commands`, once per minute with
±15 seconds of jitter. Telemetry, play-event upload, and config+package
refresh run only when the hub issues a matching station command.

The goal is to keep slow location links free for on-air playback. Clip bytes
still download from signed media URLs; that path is not the agent JSON API.

## Decisions already made

- Working hours of a station are the location `operating_hours` in
  `locations.time_zone`. Screens of one station share that clock.
- Inside an open window the station is in working hours. A gap between two
  windows of the same day is quiet (commands only) and is not night.
- Night starts at the close of the last window of that local day. A local day
  with no windows is night from 00:00 in the location zone.
- If location hours are not configured, the station stays in working-hours
  quiet mode and the hub does not enqueue night sync for it.
- Cold start: if the agent has no valid package on disk, it may fetch config
  and package once at process start, even during working hours.
- After a package is accepted, missing clips whose playlist `for_date` is
  today in the location zone download immediately, including during working
  hours. Clips for later horizon dates download only at night.
- Night cache fill is autonomous after hours: the station downloads remaining
  wanted files from the stored package without a separate cache command.
- Night hub commands are serialized on one global queue for the whole hub.
  The next station starts after both night commands are acked, or after
  15 minutes.
- Daytime `report_telemetry` and urgent today `sync_package` are not held by
  the night queue and may overlap another station's night exchange.
- Frozen agent package endpoints stay frozen: v1 overlapping-plan JSON, v2
  timed entries, v3 compact catalog. Play events stay `POST /api/agent/v1/play_events`.

## Station

### Command poll

The agent loop no longer calls `FetchConfig` or `FetchPackage` on
`PollInterval`, and no longer runs a telemetry ticker or an automatic
play-event drain.

Every cycle the station waits `60s + U[-15s, +15s]` and calls
`GET /api/agent/v1/commands`. An empty queue is a no-op. Pending commands run
as today, then the station posts `command_results`. Screen commands
(`screenshot`, `restart_stream`, `fetch_screens`, and the rest) stay
unchanged.

`GET /api/agent/v1/commands` is also the liveness signal. The hub may record
`last_command_poll_at` on the station from that request. Admin stale hints
that used telemetry interval switch to this poll (threshold: three missed
cycles, about 3 minutes).

### New station commands

All three are station-scoped (`screen_id` null), same family as
`fetch_screens`.

| Type | Station action | Ack success |
|------|----------------|-------------|
| `report_telemetry` | Build and `POST /api/agent/v1/telemetry` once | Telemetry POST succeeded |
| `sync_package` | `GET /api/agent/v1/config` then `GET` package (v3, v2 fallback as today) | Config stored and package accepted or 304 |
| `flush_play_events` | Drain the local play-event queue with existing POST rules | Queue empty |

`sync_package` acks after the JSON package is stored. Clip downloads continue
afterwards and are not part of the 15-minute night wait.

If `sync_package` fails, the command result is not ok. The previous on-disk
package keeps playing.

### Hours on the agent

`GET /api/agent/v1/config` adds:

- `time_zone` — IANA name of the location
- `operating_hours` — the same JSONB shape as the location
  (`mon`..`sun` → `[{ "start": "09:00", "end": "18:00" }]`)

Until the first successful config (disk or cold start), the agent treats
hours as unknown and stays quiet except the one-shot cold start fetch.

### Cache

Wanted files still come from the accepted package.

- Working hours, after `sync_package` or cold start: download missing files
  referenced by entries whose `for_date` equals today in `time_zone`.
- Night: download every remaining wanted file, including later horizon dates.
- At most two downloads in flight, same as today.

A clip needed for today's air that is not on disk is skipped by the existing
late/missing-file rules until the download finishes.

### Local loops that stay

Playback tick, health watcher, TV restart, Voxel ensure, and LAN media HTTP
do not call the hub. Play events still append to the local queue immediately;
they leave the disk only on `flush_play_events`.

## Hub

### Issuing commands

`AgentCommand::STATION_TYPES` gains `report_telemetry`, `sync_package`, and
`flush_play_events`. A pending command of the same type for the same station
is not created again.

Triggers:

1. `GET /admin/stations/:id` enqueues `report_telemetry`. The page renders
   the last telemetry snapshot. Fresh data appears after the station polls
   and posts; the operator can reload.
2. After `Playlists::GenerateForDate` persists a new current playlist for
   **today** in the location zone (new id/version, fingerprint changed), the
   hub enqueues `sync_package` if the station is inside an open window.
   Regen of tomorrow or a later horizon date does not enqueue a daytime
   command.
3. Night queue (below) enqueues `flush_play_events` and `sync_package`.

Manual regenerate on the station page follows the same today-vs-later rule.

### Night queue

One Solid Queue worker owns the global night exchange.

- When a location's last window of the local day closes, each of its stations
  with configured hours is appended if it is not already queued or in flight
  for this local date.
- A closed local day (no windows) enqueues at 00:00 location time.
- The worker issues both night commands to the head station, then waits until
  both are `acked` or 15 minutes have passed since issue.
- Timeout leaves unacked commands pending; the station may still pick them
  up later. The worker advances so one silent station cannot stall the hub.
- After advance, the next queued station starts.

A recurring job (every minute) detects closes and closed days. Detection uses
location zone and `Location::OperatingHours.day_bounds`.

### Logging

The hub writes one structured log line per:

- command issue: `station_id`, `command_id`, `command_type`, `issued_at`
- agent API request under `/api/agent`: `station_id` (when authenticated),
  method, path, status, `duration_ms`

Covered agent paths: commands, command_results, telemetry, play_events,
config, package v1/v2/v3, uploads.

Duration is wall time of the hub request, from start of action to response.

### Config builder

Admin station show already calls `Agent::ConfigBuilder`. The new
`time_zone` and `operating_hours` fields appear in that payload and in the
agent GET. Existing config fields stay.

## Error handling

- 401 on any agent call still pauses reporting (`reportPaused`); command poll
  also stops until the token is fixed, same as today.
- Night timeout does not delete pending commands.
- Duplicate daytime `sync_package` while one is pending is a no-op.
- Opening the station page twice while `report_telemetry` is pending does
  not enqueue a second command.
- Package GET behaviour, ETag, and snapshot rules stay as in the current
  v2/v3 contract.

## Testing

Hub (RSpec, Docker, `RAILS_ENV=test`):

- Station command types validate; pending dedup holds.
- Station show enqueues `report_telemetry` once.
- GenerateForDate of today enqueues `sync_package` only inside an open
  window; tomorrow-only regen does not.
- Night worker issues one station at a time, advances on ack and on 15
  minute timeout.
- Agent request log includes `duration_ms`.
- Config JSON includes `time_zone` and `operating_hours`.
- Existing v1/v2/v3 package and play_events contracts stay green.

Station (Go):

- Working hours: poll hits only `/commands`; no telemetry, play_events,
  config, or package on the timer.
- Jitter stays within 45–75 seconds.
- Each new command type performs the matching hub call and acks.
- Cold start without package fetches config and package once.
- After package accept in working hours, only today's missing clips
  download; later dates wait until night.
- After last window close, remaining wanted files download.

## Out of scope

- Changing frozen package JSON or play-event POST shape.
- Push or websocket from hub to station.
- Holding daytime telemetry or today `sync_package` behind the night queue.
- Downloading later-horizon clips during working hours.
- Auto night sync for locations without operating hours.
