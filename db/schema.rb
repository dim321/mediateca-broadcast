# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_27_010000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "advertising_order_line_days", force: :cascade do |t|
    t.bigint "advertising_order_line_id", null: false
    t.date "date", null: false
    t.integer "shows", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["advertising_order_line_id", "date"], name: "index_advertising_order_line_days_on_line_and_date", unique: true
    t.index ["advertising_order_line_id"], name: "index_advertising_order_line_days_on_advertising_order_line_id"
    t.check_constraint "shows > 0", name: "advertising_order_line_days_shows_positive"
  end

  create_table "advertising_order_lines", force: :cascade do |t|
    t.bigint "advertising_order_id", null: false
    t.integer "price_per_day_cents", null: false
    t.integer "total_shows", default: 0, null: false
    t.integer "total_sum_cents", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "screen_id", null: false
    t.index ["advertising_order_id", "screen_id"], name: "index_advertising_order_lines_on_order_and_screen", unique: true
    t.index ["advertising_order_id"], name: "index_advertising_order_lines_on_advertising_order_id"
    t.index ["screen_id"], name: "index_advertising_order_lines_on_screen_id"
    t.check_constraint "price_per_day_cents >= 0", name: "advertising_order_lines_price_per_day_cents_non_negative"
    t.check_constraint "total_shows >= 0", name: "advertising_order_lines_total_shows_non_negative"
    t.check_constraint "total_sum_cents >= 0", name: "advertising_order_lines_total_sum_cents_non_negative"
  end

  create_table "advertising_order_windows", force: :cascade do |t|
    t.bigint "advertising_order_id", null: false
    t.time "starts_at", null: false
    t.time "ends_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["advertising_order_id"], name: "index_advertising_order_windows_on_advertising_order_id"
    t.check_constraint "starts_at < ends_at", name: "advertising_order_windows_ends_after_starts"
  end

  create_table "advertising_orders", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "created_by_user_id", null: false
    t.string "business_sphere"
    t.bigint "media_asset_id"
    t.bigint "rotation_id", null: false
    t.string "product_name", null: false
    t.string "clip_title"
    t.integer "duration_seconds"
    t.string "placement_kind", default: "own_atmosphere", null: false
    t.string "status", default: "draft", null: false
    t.integer "coefficient_percent", default: 0, null: false
    t.integer "discount_cents", default: 0, null: false
    t.integer "total_shows", default: 0, null: false
    t.integer "total_sum_cents", default: 0, null: false
    t.integer "document_version", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "shows_per_hour"
    t.string "distribution_strategy", default: "linear", null: false
    t.string "rejection_reason"
    t.string "medium", default: "video", null: false
    t.index ["created_by_user_id"], name: "index_advertising_orders_on_created_by_user_id"
    t.index ["media_asset_id"], name: "index_advertising_orders_on_media_asset_id"
    t.index ["organization_id"], name: "index_advertising_orders_on_organization_id"
    t.index ["rotation_id"], name: "index_advertising_orders_on_rotation_id", unique: true
    t.index ["status"], name: "index_advertising_orders_on_status"
    t.check_constraint "discount_cents >= 0", name: "advertising_orders_discount_cents_non_negative"
    t.check_constraint "medium::text = ANY (ARRAY['video'::character varying::text, 'audio'::character varying::text])", name: "advertising_orders_medium_video_or_audio"
    t.check_constraint "total_shows >= 0", name: "advertising_orders_total_shows_non_negative"
    t.check_constraint "total_sum_cents >= 0", name: "advertising_orders_total_sum_cents_non_negative"
  end

  create_table "agent_commands", force: :cascade do |t|
    t.bigint "station_id", null: false
    t.bigint "screen_id"
    t.string "public_id", null: false
    t.string "command_type", null: false
    t.jsonb "params", default: {}, null: false
    t.datetime "issued_at", null: false
    t.string "status", default: "pending", null: false
    t.boolean "succeeded"
    t.string "result_error"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["public_id"], name: "index_agent_commands_on_public_id", unique: true
    t.index ["screen_id"], name: "index_agent_commands_on_screen_id"
    t.index ["station_id", "status"], name: "index_agent_commands_on_station_id_and_status"
    t.index ["station_id"], name: "index_agent_commands_on_pending_fetch_screens", unique: true, where: "(((status)::text = 'pending'::text) AND ((command_type)::text = 'fetch_screens'::text))"
    t.index ["station_id"], name: "index_agent_commands_on_pending_flush_play_events", unique: true, where: "(((status)::text = 'pending'::text) AND ((command_type)::text = 'flush_play_events'::text))"
    t.index ["station_id"], name: "index_agent_commands_on_pending_report_telemetry", unique: true, where: "(((status)::text = 'pending'::text) AND ((command_type)::text = 'report_telemetry'::text))"
    t.index ["station_id"], name: "index_agent_commands_on_pending_sync_package", unique: true, where: "(((status)::text = 'pending'::text) AND ((command_type)::text = 'sync_package'::text))"
    t.index ["station_id"], name: "index_agent_commands_on_station_id"
  end

  create_table "airtime_bookings", force: :cascade do |t|
    t.bigint "broadcast_point_group_id"
    t.datetime "created_at", null: false
    t.datetime "ends_at", null: false
    t.bigint "organization_id", null: false
    t.integer "seconds", null: false
    t.datetime "starts_at", null: false
    t.string "status", default: "confirmed", null: false
    t.datetime "updated_at", null: false
    t.index ["broadcast_point_group_id"], name: "index_airtime_bookings_on_broadcast_point_group_id"
    t.index ["organization_id", "starts_at", "ends_at"], name: "idx_on_organization_id_starts_at_ends_at_f3b48d3772"
    t.index ["organization_id"], name: "index_airtime_bookings_on_organization_id"
    t.index ["status"], name: "index_airtime_bookings_on_status"
    t.check_constraint "ends_at > starts_at", name: "airtime_bookings_ends_after_starts"
    t.check_constraint "seconds > 0", name: "airtime_bookings_seconds_positive"
  end

  create_table "broadcast_point_group_memberships", force: :cascade do |t|
    t.bigint "broadcast_point_group_id", null: false
    t.datetime "created_at", null: false
    t.bigint "screen_id", null: false
    t.datetime "updated_at", null: false
    t.index ["broadcast_point_group_id", "screen_id"], name: "index_broadcast_point_group_memberships_unique", unique: true
    t.index ["broadcast_point_group_id"], name: "idx_on_broadcast_point_group_id_7614dd11c4"
    t.index ["screen_id"], name: "index_broadcast_point_group_memberships_on_screen_id"
  end

  create_table "broadcast_point_groups", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "organization_id", null: false
    t.datetime "updated_at", null: false
    t.integer "commercial_quota_percent"
    t.string "commercial_quota_period"
    t.index ["organization_id", "name"], name: "index_broadcast_point_groups_on_organization_id_and_name", unique: true
    t.index ["organization_id"], name: "index_broadcast_point_groups_on_organization_id"
  end

  create_table "broadcast_portrait_blocks", force: :cascade do |t|
    t.bigint "broadcast_portrait_id", null: false
    t.integer "position", null: false
    t.string "kind", null: false
    t.bigint "rotation_id"
    t.string "pick_strategy"
    t.time "time_of_day"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "service_theme_id"
    t.index ["broadcast_portrait_id", "position"], name: "index_broadcast_portrait_blocks_on_portrait_and_position", unique: true
    t.index ["broadcast_portrait_id"], name: "index_broadcast_portrait_blocks_on_broadcast_portrait_id"
    t.index ["rotation_id"], name: "index_broadcast_portrait_blocks_on_rotation_id"
    t.index ["service_theme_id"], name: "index_broadcast_portrait_blocks_on_service_theme_id"
    t.check_constraint "\"position\" > 0", name: "broadcast_portrait_blocks_position_positive"
  end

  create_table "broadcast_portraits", force: :cascade do |t|
    t.string "name", null: false
    t.string "kind", default: "cyclic", null: false
    t.integer "max_commercial_in_row", default: 3, null: false
    t.integer "neutral_min_seconds", default: 10, null: false
    t.boolean "is_default", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "screen_id"
    t.bigint "service_theme_id"
    t.integer "block_frequencies_per_hour", null: false, array: true
    t.index ["is_default"], name: "index_broadcast_portraits_one_default_template", unique: true, where: "((screen_id IS NULL) AND is_default)"
    t.index ["screen_id"], name: "index_broadcast_portraits_on_screen_id"
    t.index ["screen_id"], name: "index_broadcast_portraits_on_screen_id_unique", unique: true, where: "(screen_id IS NOT NULL)"
    t.index ["service_theme_id"], name: "index_broadcast_portraits_on_service_theme_id"
    t.check_constraint "block_frequencies_per_hour <@ ARRAY[1, 2, 3, 4, 5, 6, 10, 12, 20, 30]", name: "broadcast_portraits_block_frequencies_catalog"
    t.check_constraint "cardinality(block_frequencies_per_hour) >= 1", name: "broadcast_portraits_block_frequencies_present"
    t.check_constraint "max_commercial_in_row > 0", name: "broadcast_portraits_max_commercial_in_row_positive"
    t.check_constraint "neutral_min_seconds = ANY (ARRAY[5, 10])", name: "broadcast_portraits_neutral_min_seconds_allowed"
  end

  create_table "directory_business_spheres", force: :cascade do |t|
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "lower((name)::text)", name: "index_directory_business_spheres_on_lower_name", unique: true
  end

  create_table "locations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.jsonb "operating_hours", default: {}, null: false
    t.string "time_zone", default: "UTC", null: false
    t.string "address", null: false
    t.index ["name"], name: "index_locations_on_name", unique: true
  end

  create_table "media_assets", force: :cascade do |t|
    t.string "content_kind", null: false
    t.string "content_type", null: false
    t.datetime "created_at", null: false
    t.integer "duration_seconds"
    t.jsonb "metadata", default: {}, null: false
    t.bigint "organization_id", null: false
    t.string "processing_status", default: "pending", null: false
    t.datetime "updated_at", null: false
    t.bigint "uploaded_by_id"
    t.string "visibility", null: false
    t.bigint "content_validated_by_id"
    t.datetime "content_validated_at"
    t.string "orientation", default: "portrait", null: false
    t.boolean "strip_audio", default: true, null: false
    t.integer "duration_ms"
    t.index ["content_type"], name: "index_media_assets_on_content_type"
    t.index ["content_validated_by_id"], name: "index_media_assets_on_content_validated_by_id"
    t.index ["organization_id", "created_at"], name: "index_media_assets_on_organization_id_and_created_at", order: { created_at: :desc }
    t.index ["organization_id", "processing_status"], name: "index_media_assets_on_organization_id_and_processing_status"
    t.index ["organization_id"], name: "index_media_assets_on_organization_id"
    t.index ["uploaded_by_id"], name: "index_media_assets_on_uploaded_by_id"
    t.index ["visibility"], name: "index_media_assets_on_visibility"
  end

  create_table "media_plan_screens", force: :cascade do |t|
    t.bigint "media_plan_id", null: false
    t.bigint "screen_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["media_plan_id", "screen_id"], name: "index_media_plan_screens_on_plan_and_screen", unique: true
    t.index ["media_plan_id"], name: "index_media_plan_screens_on_media_plan_id"
    t.index ["screen_id"], name: "index_media_plan_screens_on_screen_id"
  end

  create_table "media_plans", force: :cascade do |t|
    t.bigint "airtime_booking_id", null: false
    t.bigint "broadcast_point_group_id"
    t.datetime "created_at", null: false
    t.datetime "ends_at", null: false
    t.bigint "organization_id", null: false
    t.bigint "rotation_id", null: false
    t.datetime "starts_at", null: false
    t.string "status", default: "active", null: false
    t.datetime "updated_at", null: false
    t.string "placement_kind", default: "own_atmosphere", null: false
    t.integer "shows_per_hour"
    t.bigint "advertising_order_line_id"
    t.index ["advertising_order_line_id"], name: "index_media_plans_on_advertising_order_line_id"
    t.index ["airtime_booking_id"], name: "index_media_plans_on_airtime_booking_id"
    t.index ["broadcast_point_group_id"], name: "index_media_plans_on_broadcast_point_group_id"
    t.index ["organization_id", "starts_at", "ends_at"], name: "index_media_plans_on_organization_id_and_starts_at_and_ends_at"
    t.index ["organization_id"], name: "index_media_plans_on_organization_id"
    t.index ["placement_kind"], name: "index_media_plans_on_placement_kind"
    t.index ["rotation_id"], name: "index_media_plans_on_rotation_id"
    t.index ["status"], name: "index_media_plans_on_status"
  end

  create_table "ops_backups", id: :serial, force: :cascade do |t|
    t.string "name", null: false
    t.string "tag", null: false
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
  end

  create_table "organizations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "kind", default: "client", null: false
    t.string "name", null: false
    t.string "time_zone", default: "UTC", null: false
    t.datetime "updated_at", null: false
    t.index ["kind"], name: "index_organizations_one_operator", unique: true, where: "((kind)::text = 'operator'::text)"
  end

  create_table "play_logs", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "media_asset_id", null: false
    t.bigint "organization_id", null: false
    t.bigint "screen_id", null: false
    t.string "source", default: "agent", null: false
    t.datetime "started_at", null: false
    t.datetime "updated_at", null: false
    t.index ["media_asset_id"], name: "index_play_logs_on_media_asset_id"
    t.index ["organization_id", "started_at"], name: "index_play_logs_on_organization_id_and_started_at"
    t.index ["organization_id"], name: "index_play_logs_on_organization_id"
    t.index ["screen_id", "started_at"], name: "index_play_logs_on_screen_id_and_started_at"
    t.index ["screen_id"], name: "index_play_logs_on_screen_id"
  end

  create_table "playlist_item_screens", force: :cascade do |t|
    t.bigint "playlist_item_id", null: false
    t.bigint "screen_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["playlist_item_id", "screen_id"], name: "index_playlist_item_screens_on_item_and_screen", unique: true
    t.index ["playlist_item_id"], name: "index_playlist_item_screens_on_playlist_item_id"
    t.index ["screen_id"], name: "index_playlist_item_screens_on_screen_id"
  end

  create_table "playlist_items", force: :cascade do |t|
    t.bigint "playlist_id", null: false
    t.integer "position", null: false
    t.bigint "media_asset_id", null: false
    t.integer "offset_seconds", null: false
    t.integer "duration_seconds", null: false
    t.string "source_kind", null: false
    t.bigint "media_plan_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "duration_ms"
    t.integer "offset_ms"
    t.index ["media_asset_id"], name: "index_playlist_items_on_media_asset_id"
    t.index ["media_plan_id"], name: "index_playlist_items_on_media_plan_id"
    t.index ["playlist_id", "position"], name: "index_playlist_items_on_playlist_and_position", unique: true
    t.index ["playlist_id"], name: "index_playlist_items_on_playlist_id"
    t.check_constraint "\"position\" > 0", name: "playlist_items_position_positive"
    t.check_constraint "duration_seconds > 0", name: "playlist_items_duration_seconds_positive"
    t.check_constraint "offset_seconds >= 0", name: "playlist_items_offset_seconds_non_negative"
  end

  create_table "playlists", force: :cascade do |t|
    t.bigint "station_id", null: false
    t.date "for_date", null: false
    t.integer "version", default: 1, null: false
    t.string "status", default: "current", null: false
    t.datetime "generated_at"
    t.string "etag"
    t.datetime "broadcast_day_starts_at"
    t.string "fingerprint"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "timeline_slots"
    t.index ["station_id", "for_date"], name: "index_playlists_on_station_id_and_for_date"
    t.index ["station_id", "for_date"], name: "index_playlists_unique_current_per_station_date", unique: true, where: "((status)::text = 'current'::text)"
    t.index ["station_id"], name: "index_playlists_on_station_id"
  end

  create_table "profiles", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "business_sphere_id"
    t.string "brand"
    t.string "holding"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["business_sphere_id"], name: "index_profiles_on_business_sphere_id"
    t.index ["organization_id"], name: "index_profiles_on_organization_id", unique: true
  end

  create_table "rotation_items", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "display_duration_seconds"
    t.bigint "media_asset_id", null: false
    t.integer "position", null: false
    t.bigint "rotation_id", null: false
    t.datetime "updated_at", null: false
    t.index ["media_asset_id"], name: "index_rotation_items_on_media_asset_id"
    t.index ["rotation_id", "position"], name: "index_rotation_items_on_rotation_id_and_position", unique: true
    t.index ["rotation_id"], name: "index_rotation_items_on_rotation_id"
  end

  create_table "rotations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "organization_id", null: false
    t.datetime "updated_at", null: false
    t.boolean "system_managed", default: false, null: false
    t.index ["organization_id", "name"], name: "index_rotations_on_organization_id_and_name", unique: true
    t.index ["organization_id"], name: "index_rotations_on_organization_id"
  end

  create_table "screen_tags", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "screen_id", null: false
    t.bigint "tag_id", null: false
    t.datetime "updated_at", null: false
    t.index ["screen_id", "tag_id"], name: "index_screen_tags_on_screen_id_and_tag_id", unique: true
    t.index ["screen_id"], name: "index_screen_tags_on_screen_id"
    t.index ["tag_id"], name: "index_screen_tags_on_tag_id"
  end

  create_table "screen_telemetry_snapshots", force: :cascade do |t|
    t.bigint "screen_id", null: false
    t.bigint "station_id", null: false
    t.datetime "reported_at", null: false
    t.boolean "reachable", default: false, null: false
    t.boolean "agent_ok", default: false, null: false
    t.boolean "playing", default: false, null: false
    t.string "url", default: "", null: false
    t.string "wakefulness", default: "", null: false
    t.integer "stream_port", default: 0, null: false
    t.integer "broadcast_clients", default: 0, null: false
    t.string "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "buffer_ms"
    t.string "device_kind"
    t.index ["screen_id"], name: "index_screen_telemetry_snapshots_on_screen_id", unique: true
    t.index ["station_id"], name: "index_screen_telemetry_snapshots_on_station_id"
    t.check_constraint "device_kind IS NULL OR (device_kind::text = ANY (ARRAY['tv'::character varying::text, 'mediabox'::character varying::text]))", name: "screen_telemetry_snapshots_device_kind_tv_or_mediabox"
  end

  create_table "screens", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.string "orientation", default: "landscape", null: false
    t.bigint "station_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "owner_organization_id"
    t.boolean "inherit_operating_hours_from_location", default: true, null: false
    t.jsonb "operating_hours", default: {}, null: false
    t.macaddr "mac_address"
    t.inet "ip_address"
    t.boolean "network_registered", default: false, null: false
    t.string "device_kind"
    t.index ["owner_organization_id"], name: "index_screens_on_owner_organization_id"
    t.index ["station_id", "mac_address"], name: "index_screens_on_station_id_and_mac_address", unique: true, where: "(mac_address IS NOT NULL)"
    t.index ["station_id", "name"], name: "index_screens_on_station_id_and_name", unique: true
    t.index ["station_id"], name: "index_screens_on_station_id"
    t.check_constraint "device_kind IS NULL OR (device_kind::text = ANY (ARRAY['tv'::character varying::text, 'mediabox'::character varying::text]))", name: "screens_device_kind_tv_or_mediabox"
    t.check_constraint "ip_address IS NULL OR family(ip_address) = 4 AND masklen(ip_address) = 32", name: "screens_ip_address_is_ipv4_host"
  end

  create_table "service_themes", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.bigint "header_start_rotation_id", null: false
    t.bigint "header_end_rotation_id", null: false
    t.bigint "welcome_rotation_id", null: false
    t.bigint "close_rotation_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "neutral_rotation_id", null: false
    t.string "medium", default: "video", null: false
    t.index ["close_rotation_id"], name: "index_service_themes_on_close_rotation_id"
    t.index ["header_end_rotation_id"], name: "index_service_themes_on_header_end_rotation_id"
    t.index ["header_start_rotation_id"], name: "index_service_themes_on_header_start_rotation_id"
    t.index ["neutral_rotation_id"], name: "index_service_themes_on_neutral_rotation_id"
    t.index ["organization_id", "name"], name: "index_service_themes_on_organization_id_and_name", unique: true
    t.index ["organization_id"], name: "index_service_themes_on_organization_id"
    t.index ["welcome_rotation_id"], name: "index_service_themes_on_welcome_rotation_id"
    t.check_constraint "medium::text = ANY (ARRAY['video'::character varying::text, 'audio'::character varying::text])", name: "service_themes_medium_video_or_audio"
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "station_package_snapshots", force: :cascade do |t|
    t.bigint "station_id", null: false
    t.string "api_version", null: false
    t.text "validity_key", null: false
    t.string "etag", limit: 64, null: false
    t.jsonb "payload", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["station_id", "api_version"], name: "index_station_package_snapshots_on_station_id_and_api_version", unique: true
    t.index ["station_id"], name: "index_station_package_snapshots_on_station_id"
    t.check_constraint "api_version::text = ANY (ARRAY['v2'::character varying::text, 'v3'::character varying::text])", name: "station_package_snapshots_api_version_allowed"
    t.check_constraint "etag::text ~ '^[0-9a-f]{64}$'::text", name: "station_package_snapshots_etag_sha256"
  end

  create_table "station_stream_channels", force: :cascade do |t|
    t.bigint "station_id", null: false
    t.string "timeline_digest", limit: 64, null: false
    t.integer "stream_port", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["station_id", "stream_port"], name: "index_station_stream_channels_on_station_id_and_stream_port", unique: true
    t.index ["station_id", "timeline_digest"], name: "idx_on_station_id_timeline_digest_de27fa898a", unique: true
    t.index ["station_id"], name: "index_station_stream_channels_on_station_id"
    t.check_constraint "stream_port >= 8091 AND stream_port <= 8190", name: "station_stream_channels_stream_port_in_pool"
  end

  create_table "station_telemetry_snapshots", force: :cascade do |t|
    t.bigint "station_id", null: false
    t.datetime "reported_at", null: false
    t.integer "uptime_seconds", null: false
    t.string "package_etag", default: "", null: false
    t.boolean "broadcast_ok", default: false, null: false
    t.jsonb "ignored_screen_ids", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "agent_version"
    t.string "broadcast_error"
    t.bigint "disk_free_bytes"
    t.integer "cache_ready_count"
    t.integer "cache_wanted_count"
    t.index ["station_id"], name: "index_station_telemetry_snapshots_on_station_id", unique: true
  end

  create_table "station_tv_monitors", force: :cascade do |t|
    t.bigint "station_id", null: false
    t.integer "health_interval_seconds", default: 30, null: false
    t.boolean "auto_restart_when_not_playing", default: true, null: false
    t.integer "telemetry_interval_seconds", default: 60, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["station_id"], name: "index_station_tv_monitors_on_station_id", unique: true
  end

  create_table "stations", force: :cascade do |t|
    t.string "agent_token_digest"
    t.datetime "created_at", null: false
    t.bigint "location_id", null: false
    t.string "name", null: false
    t.integer "offline_cache_hours", default: 24, null: false
    t.datetime "updated_at", null: false
    t.string "medium", default: "video", null: false
    t.index ["location_id", "name"], name: "index_stations_on_location_id_and_name", unique: true
    t.index ["location_id"], name: "index_stations_on_location_id"
    t.check_constraint "medium::text = ANY (ARRAY['video'::character varying::text, 'audio'::character varying::text])", name: "stations_medium_video_or_audio"
  end

  create_table "tags", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.index "lower((name)::text)", name: "index_tags_on_lower_name", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email", null: false
    t.bigint "organization_id", null: false
    t.string "password_digest", null: false
    t.string "role", default: "manager", null: false
    t.datetime "updated_at", null: false
    t.string "first_name"
    t.string "last_name"
    t.string "phone"
    t.string "job_title"
    t.string "telegram"
    t.string "location"
    t.string "status", default: "active", null: false
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["organization_id"], name: "index_users_on_organization_id"
    t.index ["role"], name: "index_users_on_role"
    t.index ["status"], name: "index_users_on_status"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "advertising_order_line_days", "advertising_order_lines", on_delete: :cascade
  add_foreign_key "advertising_order_lines", "advertising_orders", on_delete: :cascade
  add_foreign_key "advertising_order_lines", "screens", on_delete: :restrict
  add_foreign_key "advertising_order_windows", "advertising_orders", on_delete: :cascade
  add_foreign_key "advertising_orders", "media_assets", on_delete: :restrict
  add_foreign_key "advertising_orders", "organizations", on_delete: :restrict
  add_foreign_key "advertising_orders", "rotations", on_delete: :restrict
  add_foreign_key "advertising_orders", "users", column: "created_by_user_id", on_delete: :restrict
  add_foreign_key "agent_commands", "screens"
  add_foreign_key "agent_commands", "stations"
  add_foreign_key "airtime_bookings", "broadcast_point_groups"
  add_foreign_key "airtime_bookings", "organizations"
  add_foreign_key "broadcast_point_group_memberships", "broadcast_point_groups", on_delete: :cascade
  add_foreign_key "broadcast_point_group_memberships", "screens"
  add_foreign_key "broadcast_point_groups", "organizations"
  add_foreign_key "broadcast_portrait_blocks", "broadcast_portraits", on_delete: :cascade
  add_foreign_key "broadcast_portrait_blocks", "rotations", on_delete: :restrict
  add_foreign_key "broadcast_portrait_blocks", "service_themes", on_delete: :restrict
  add_foreign_key "broadcast_portraits", "screens", on_delete: :cascade
  add_foreign_key "broadcast_portraits", "service_themes", on_delete: :restrict
  add_foreign_key "media_assets", "organizations"
  add_foreign_key "media_assets", "users", column: "content_validated_by_id", on_delete: :nullify
  add_foreign_key "media_assets", "users", column: "uploaded_by_id", on_delete: :nullify
  add_foreign_key "media_plan_screens", "media_plans", on_delete: :cascade
  add_foreign_key "media_plan_screens", "screens", on_delete: :cascade
  add_foreign_key "media_plans", "advertising_order_lines", on_delete: :restrict
  add_foreign_key "media_plans", "airtime_bookings", on_delete: :restrict
  add_foreign_key "media_plans", "broadcast_point_groups", on_delete: :restrict
  add_foreign_key "media_plans", "organizations"
  add_foreign_key "media_plans", "rotations", on_delete: :restrict
  add_foreign_key "play_logs", "media_assets"
  add_foreign_key "play_logs", "organizations"
  add_foreign_key "play_logs", "screens"
  add_foreign_key "playlist_item_screens", "playlist_items", on_delete: :cascade
  add_foreign_key "playlist_item_screens", "screens", on_delete: :cascade
  add_foreign_key "playlist_items", "media_assets", on_delete: :restrict
  add_foreign_key "playlist_items", "media_plans", on_delete: :nullify
  add_foreign_key "playlist_items", "playlists", on_delete: :cascade
  add_foreign_key "playlists", "stations", on_delete: :restrict
  add_foreign_key "profiles", "directory_business_spheres", column: "business_sphere_id", on_delete: :restrict
  add_foreign_key "profiles", "organizations", on_delete: :cascade
  add_foreign_key "rotation_items", "media_assets", on_delete: :restrict
  add_foreign_key "rotation_items", "rotations"
  add_foreign_key "rotations", "organizations"
  add_foreign_key "screen_tags", "screens"
  add_foreign_key "screen_tags", "tags"
  add_foreign_key "screen_telemetry_snapshots", "screens"
  add_foreign_key "screen_telemetry_snapshots", "stations"
  add_foreign_key "screens", "organizations", column: "owner_organization_id"
  add_foreign_key "screens", "stations"
  add_foreign_key "service_themes", "organizations", on_delete: :restrict
  add_foreign_key "service_themes", "rotations", column: "close_rotation_id", on_delete: :restrict
  add_foreign_key "service_themes", "rotations", column: "header_end_rotation_id", on_delete: :restrict
  add_foreign_key "service_themes", "rotations", column: "header_start_rotation_id", on_delete: :restrict
  add_foreign_key "service_themes", "rotations", column: "neutral_rotation_id", on_delete: :restrict
  add_foreign_key "service_themes", "rotations", column: "welcome_rotation_id", on_delete: :restrict
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "station_package_snapshots", "stations", on_delete: :cascade
  add_foreign_key "station_stream_channels", "stations", on_delete: :cascade
  add_foreign_key "station_telemetry_snapshots", "stations"
  add_foreign_key "station_tv_monitors", "stations"
  add_foreign_key "stations", "locations"
  add_foreign_key "users", "organizations"
end
