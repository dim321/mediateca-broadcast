# Agent API v3

Successor of [`agent-api-v2.md`](agent-api-v2.md). Updated station agents pull
`GET /api/agent/v3/package`. `GET /api/agent/v2/package` stays frozen for agents
that have not received the binary update.

## Authentication

Same as v1 and v2: `Authorization: Bearer <agent-token>`. Missing, malformed, and
invalid credentials receive HTTP `401`:

```json
{ "error": "unauthorized" }
```

## GET `/api/agent/v3/package`

Returns HTTP `200` and an `ETag` header. `Cache-Control` is `private, must-revalidate`.
The `etag` and `version` values are the same SHA-256 checksum of the unclipped
compact projection `{catalog, entries}` (without `generated_at` / `valid_until`).
A clip ending does not move the checksum while playlists and catalog URLs stay put.
A catalog URL query change, timing change, screen change, media change, or
`source_kind` change moves the checksum.

A request with `If-None-Match` equal to that ETag receives HTTP `304` and no body.
The station keeps the last stored list and computes covering locally.

The body lists media once in `catalog` and points each remaining position at
`media_id`. It never returns `204`. There is no `schema_version` discriminator
and no `screen_map`; the URL is the version. The response never falls back to a
v1 or v2 body.

```json
{
  "version": "sha256",
  "etag": "sha256",
  "generated_at": "2026-09-02T12:00:00Z",
  "valid_until": "2026-09-03T12:00:00Z",
  "catalog": [
    {
      "id": 19,
      "url": "http://10.11.0.2:9000/media/...?X-Amz-Signature=...",
      "mime_type": "video/mp2t"
    }
  ],
  "entries": [
    {
      "for_date": "2026-09-02",
      "broadcast_day_starts_at": "2026-09-02T02:00:00Z",
      "position": 1,
      "offset_seconds": 0,
      "offset_ms": 0,
      "starts_at": "2026-09-02T02:00:00Z",
      "duration_seconds": 10,
      "duration_ms": 10040,
      "source_kind": "service",
      "media_plan_id": null,
      "screen_ids": [7, 8],
      "media_id": 19
    }
  ]
}
```

The unclipped set is the same inclusion as v2: **current** playlists on
`Playlists::EnqueueRegen.horizon_dates`, ordered by `for_date` then `position`.
An item without a delivery attachment is omitted. `position` stays the playlist
item number. `duration_seconds` and `offset_seconds` stay integers. When the
item has both `duration_ms` and `offset_ms`, the entry also includes those
integer millisecond fields; if either column is null, the millisecond keys are
omitted. `starts_at` matches v2.

After inclusion, a position stays in the `200` body only when its end is strictly
later than the request `now`. End is `starts_at` plus duration: `duration_ms`
milliseconds when millisecond timing is present and `duration_ms > 0`, otherwise
`duration_seconds` seconds. A position whose `starts_at` is missing is omitted
from the clipped body. A clip that has started and not ended stays. There is no
grace window.

`catalog` is an array of `{id, url, mime_type}`, unique by `id`, sorted by `id`.
The `200` catalog contains exactly the unique `media_id` values of remaining
entries. `url` is built by the same `Agent::BroadcastMediaUrl` path as v2,
including the presigned query. The hub does not emit a remaining `media_id`
that is missing from catalog or whose catalog row lacks `url` or `mime_type`.

No current playlist for a horizon date, or a current playlist with zero remaining
items, contributes no rows. A full miss and a closed day both return HTTP `200`
with `"catalog": []` and `"entries": []`. A partial miss returns the remaining
rows of the dates that already have a current playlist. Missing current
playlists enqueue `Playlists::GenerateForDateJob`; the request does not generate
inline.

`source_kind` is one of `media_plan`, `filler`, `insertion`, `service`.
`media_plan_id` is present only for commercial items copied from an occupying
plan.

Play events stay `POST /api/agent/v1/play_events`. `media_asset_id` is the
catalog `id`, the same `media_assets.id` as v2.

## Compatibility

`GET /api/agent/v2/package` keeps nested `media`, `screen_map`, and the v2 ETag
rule. `GET /api/agent/v1/package` is unchanged. Stations that have not updated
their binary keep calling v2.
