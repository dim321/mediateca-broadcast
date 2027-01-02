# frozen_string_literal: true

module AdminHelper
  NAV_SECTIONS = [
    {
      key: :orders,
      items: [
        { key: :advertising_orders, path: :admin_advertising_orders_path, controllers: %w[admin/advertising_orders] }
      ]
    },
    {
      key: :clients,
      items: [
        { key: :organizations, path: :admin_organizations_path, controllers: %w[admin/organizations] },
        { key: :users, path: :admin_users_path, controllers: %w[admin/users] }
      ]
    },
    {
      key: :screen_fleet,
      items: [
        { key: :locations, path: :admin_locations_path, controllers: %w[admin/locations] },
        { key: :stations, path: :admin_stations_path, controllers: %w[admin/stations] },
        { key: :broadcast_portraits, path: :admin_broadcast_portraits_path, controllers: %w[admin/broadcast_portraits] },
        { key: :screens, path: :admin_screens_path, controllers: %w[admin/screens] },
        { key: :broadcast_point_groups, path: :admin_broadcast_point_groups_path, controllers: %w[admin/broadcast_point_groups] },
        { key: :screen_tags, path: :admin_screen_tags_path, controllers: %w[admin/screen_tags] },
        { key: :broadcast_point_group_memberships, path: :admin_broadcast_point_group_memberships_path, controllers: %w[admin/broadcast_point_group_memberships] }
      ]
    },
    {
      key: :media_library,
      items: [
        { key: :media_assets, path: :admin_media_assets_path, controllers: %w[admin/media_assets] }
      ]
    },
    {
      key: :service_library,
      items: [
        { key: :service_themes, path: :admin_service_themes_path, controllers: %w[admin/service_themes admin/service_theme_clips] }
      ]
    },
    {
      items: [
        { key: :play_logs, path: :admin_play_logs_path, controllers: %w[admin/play_logs] },
        { key: :solid_queue, path: :admin_solid_queue_path, controllers: %w[admin/solid_queue] }
      ]
    },
    {
      key: :directories,
      items: [
        { key: :business_spheres, path: :admin_directory_business_spheres_path, controllers: %w[admin/directory/business_spheres] },
        { key: :tags, path: :admin_tags_path, controllers: %w[admin/tags] }
      ]
    }
  ].freeze

  NAV_ITEMS = NAV_SECTIONS.flat_map { |section| section.fetch(:items) }.freeze

  # Heroicons solid mini (20×20) paths for sidebar group headers.
  NAV_GROUP_ICON_PATHS = {
    orders: "M2 6a2 2 0 012-2h12a2 2 0 012 2v2a2 2 0 100 4v2a2 2 0 01-2 2H4a2 2 0 01-2-2v-2a2 2 0 100-4V6z",
    clients: "M9 6a3 3 0 11-6 0 3 3 0 016 0zM17 6a3 3 0 11-6 0 3 3 0 016 0zM12.93 17c.046-.327.07-.66.07-1a6.97 6.97 0 00-1.5-4.33A5 5 0 0119 16v1h-6.07zM6 11a5 5 0 015 5v1H1v-1a5 5 0 015-5z",
    screen_fleet: "M3 4a1 1 0 011-1h12a1 1 0 011 1v8a1 1 0 01-1 1H4a1 1 0 01-1-1V4zm2 10a1 1 0 00-1 1v1a1 1 0 001 1h10a1 1 0 001-1v-1a1 1 0 00-1-1H5z",
    media_library: "M4 3a2 2 0 00-2 2v10a2 2 0 002 2h12a2 2 0 002-2V5a2 2 0 00-2-2H4zm12 12H4l4-8 3 6 2-4 3 6z",
    service_library: "M4 2a2 2 0 00-2 2v11a3 3 0 106 0V4a2 2 0 00-2-2H4zm1 14a1 1 0 100-2 1 1 0 000 2zm8-14a2 2 0 00-2 2v11a3 3 0 106 0V4a2 2 0 00-2-2h-2zm1 14a1 1 0 100-2 1 1 0 000 2z",
    directories: "M9 4.804A7.968 7.968 0 005.5 4c-1.255 0-2.443.29-3.5.804v10A7.969 7.969 0 015.5 14c1.669 0 3.218.51 4.5 1.385A7.962 7.962 0 0114.5 14c1.255 0 2.443.29 3.5.804v-10A7.968 7.968 0 0014.5 4c-1.255 0-2.443.29-3.5.804V12a1 1 0 11-2 0V4.804z"
  }.freeze

  def admin_nav_sections
    NAV_SECTIONS
  end

  def admin_nav_items
    NAV_ITEMS
  end

  def admin_ransack_filtered?
    query = params[:q]
    return false unless query.respond_to?(:except)

    query.except(:s, "s").values.flatten.any?(&:present?)
  end

  def admin_nav_active?(item)
    item[:controllers].include?(controller_path)
  end

  def admin_nav_section_active?(section)
    section.fetch(:items).any? { |item| admin_nav_active?(item) }
  end

  def admin_nav_group_icon(key)
    path = NAV_GROUP_ICON_PATHS[key.to_sym]
    return if path.blank?

    tag.svg(
      class: "w-4 h-4 shrink-0 text-gray-500",
      "aria-hidden": "true",
      xmlns: "http://www.w3.org/2000/svg",
      fill: "currentColor",
      viewBox: "0 0 20 20"
    ) do
      tag.path(d: path)
    end
  end

  def admin_nav_link_options(item)
    { class: admin_nav_link_class(item) }
  end

  def admin_nav_link_class(item)
    base = "flex items-center p-2 rounded-lg group"
    if admin_nav_active?(item)
      "#{base} text-gray-900 bg-gray-100"
    else
      "#{base} text-gray-900 hover:bg-gray-100"
    end
  end

  def admin_flash_class(type)
    case type.to_s
    when "notice"
      "p-4 mb-4 text-sm text-green-800 rounded-lg bg-green-50"
    when "warning"
      "p-4 mb-4 text-sm text-yellow-800 rounded-lg bg-yellow-50"
    else
      "p-4 mb-4 text-sm text-red-800 rounded-lg bg-red-50"
    end
  end

  def admin_primary_button_class
    "text-white bg-blue-700 hover:bg-blue-800 focus:ring-4 focus:outline-none focus:ring-blue-300 font-medium rounded-lg text-sm px-5 py-2.5 text-center"
  end

  def admin_disabled_button_class
    "text-gray-400 bg-gray-200 cursor-not-allowed font-medium rounded-lg text-sm px-5 py-2.5 text-center"
  end

  def admin_secondary_button_class
    "text-gray-900 bg-white border border-gray-300 hover:bg-gray-100 focus:ring-4 focus:ring-gray-200 font-medium rounded-lg text-sm px-5 py-2.5"
  end

  def admin_danger_button_class
    "text-white bg-red-700 hover:bg-red-800 focus:ring-4 focus:outline-none focus:ring-red-300 font-medium rounded-lg text-sm px-5 py-2.5"
  end

  def admin_input_class
    "bg-gray-50 border border-gray-300 text-gray-900 text-sm rounded-lg focus:ring-blue-500 focus:border-blue-500 block w-full p-2.5"
  end

  def admin_label_class
    "block mb-2 text-sm font-medium text-gray-900"
  end

  def admin_select_class
    admin_input_class
  end

  def admin_checkbox_class
    "w-4 h-4 text-blue-600 bg-gray-100 border-gray-300 rounded focus:ring-blue-500"
  end

  def admin_enum_label(record, attribute)
    value = record.public_send(attribute)
    return t("admin.crud.none") if value.blank?

    t("enums.#{record.model_name.i18n_key}.#{attribute}.#{value}")
  end

  def admin_advertising_order_status_class(status)
    case status.to_s
    when "active"
      "bg-green-100 text-green-800 ring-green-600/20"
    when "rejected"
      "bg-red-100 text-red-800 ring-red-600/20"
    when "draft"
      "bg-yellow-100 text-yellow-800 ring-yellow-600/20"
    when "cancelled"
      "bg-orange-100 text-orange-800 ring-orange-600/20"
    when "pending_moderation"
      "bg-blue-100 text-blue-800 ring-blue-600/20"
    when "completed"
      "bg-purple-100 text-purple-800 ring-purple-600/20"
    else
      "bg-gray-100 text-gray-700 ring-gray-500/20"
    end
  end

  def admin_advertising_order_status_badge(order)
    tag.span(
      admin_enum_label(order, :status),
      class: "inline-flex items-center rounded-md px-2 py-1 text-xs font-medium ring-1 ring-inset #{admin_advertising_order_status_class(order.status)}"
    )
  end

  def admin_enum_options(model, attribute)
    model.public_send(attribute.to_s.pluralize).keys.map do |key|
      [ t("enums.#{model.model_name.i18n_key}.#{attribute}.#{key}"), key ]
    end
  end

  def admin_record_label(record)
    return t("admin.crud.none") if record.nil?

    record.try(:display_name).presence ||
      record.try(:name).presence ||
      record.try(:email).presence ||
      record.try(:product_name).presence ||
      "#{record.model_name.human} ##{record.id}"
  end


  def admin_link_to_record(record)
    return t("admin.crud.none") if record.nil?

    link_to admin_record_label(record), admin_record_path(record), class: "text-blue-700 hover:underline"
  end

  def admin_screen_portrait_choices(screen)
    templates = BroadcastPortrait.templates.order(:name).map { |portrait| [ portrait.name, portrait.id ] }
    current_name = screen.broadcast_portrait&.name.presence || t("admin.crud.none")
    [ [ current_name, "" ] ] + templates
  end

  def admin_media_asset_reference_link(entry)
    case entry.kind
    when :rotation, :advertising_order
      admin_link_to_record(entry.record)
    when :service_theme
      link_to admin_service_theme_reference_label(entry), admin_service_theme_path(entry.record),
        class: "text-blue-700 hover:underline"
    when :playlist
      link_to admin_playlist_reference_label(entry.record), admin_station_path(entry.record.station),
        class: "text-blue-700 hover:underline"
    end
  end

  def admin_media_asset_play_log_link(play_log)
    link_to(
      t("admin.media_assets.references.play_log", screen: play_log.screen.name, time: l(play_log.started_at, format: :long)),
      admin_play_log_path(play_log),
      class: "text-blue-700 hover:underline"
    )
  end

  def admin_service_theme_reference_label(entry)
    t(
      "admin.media_assets.references.service_theme",
      theme: entry.record.name,
      folder: admin_service_theme_folder_label(entry.role)
    )
  end

  def admin_playlist_reference_label(playlist)
    t(
      "admin.media_assets.references.playlist",
      station: playlist.station.name,
      date: l(playlist.for_date, format: :long)
    )
  end

  def admin_service_theme_folder_label(role)
    kind = ServiceTheme::ROTATION_ROLES[role.to_sym]
    key = kind ? "enums.broadcast_portrait_block.kind.#{kind}" : "admin.service_themes.folder_labels.#{role}"
    t(key)
  end

  def admin_record_path(record)
    case record
    when ::Directory::BusinessSphere then [ :admin, :directory, record ]
    else [ :admin, record ]
    end
  end

  def admin_boolean(value)
    value ? t("admin.crud.yes") : t("admin.crud.no")
  end

  def admin_attachment_name(attachment)
    return t("admin.crud.none") unless attachment&.attached?

    attachment.filename.to_s
  end

  def admin_flash_for(resource, action)
    t("admin.#{resource}.#{action}", default: t("admin.crud.#{action}"))
  end

  def admin_validated_theme_clip_options(rotation, content_type:, content_kinds:)
    MediaAsset.public_send(:"content_type_#{content_type}")
      .where(organization_id: rotation.organization_id, content_kind: content_kinds)
      .where.not(content_validated_at: nil)
      .where.not(content_validated_by_id: nil)
      .where.not(id: rotation.rotation_items.select(:media_asset_id))
      .includes(file_attachment: :blob)
      .filter_map { |asset| [ asset.file.filename.to_s, asset.id ] if asset.file.attached? }
  end

  def admin_validated_service_clip_options(rotation, content_kinds: ServiceTheme.clip_content_kinds_for("video"))
    admin_validated_theme_clip_options(rotation, content_type: :service, content_kinds:)
  end

  def admin_uptime(seconds)
    return t("admin.crud.none") if seconds.nil?

    total = seconds.to_i
    return t("admin.stations.uptime_seconds", count: total) if total < 60

    hours = total / 3600
    minutes = (total % 3600) / 60
    parts = []
    parts << t("admin.stations.uptime_hours", count: hours) if hours.positive?
    parts << t("admin.stations.uptime_minutes", count: minutes) if minutes.positive? || hours.zero?
    parts.join(" ")
  end

  def admin_telemetry_age(reported_at, now: Time.current)
    return t("admin.crud.none") if reported_at.blank?

    distance_of_time_in_words(reported_at, now, include_seconds: true)
  end

  def admin_telemetry_stale?(reported_at, interval_seconds:, now: Time.current, threshold_factor: 3)
    return false if reported_at.blank?

    interval = [ interval_seconds.to_i, 1 ].max
    reported_at < (now - (threshold_factor * interval).seconds)
  end

  def admin_station_poll_stale?(last_command_poll_at, now: Time.current)
    return true if last_command_poll_at.blank?

    last_command_poll_at < (now - 180.seconds)
  end

  def admin_telemetry_url(url, length: 56)
    return t("admin.crud.none") if url.blank?

    truncated = truncate(url, length: length, omission: "…")
    tag.span(truncated, title: url, class: "font-mono text-xs break-all")
  end

  def admin_telemetry_show_wakefulness?(rows)
    rows.any? { |row| row.wakefulness.present? }
  end

  def admin_telemetry_show_device_kind?(rows)
    rows.any? { |row| row.device_kind.present? }
  end

  def admin_telemetry_show_buffer_ms?(rows)
    rows.any? { |row| !row.buffer_ms.nil? }
  end

  def admin_device_kind_label(kind)
    return t("admin.crud.none") if kind.blank?

    t("enums.screen.device_kind.#{kind}", default: kind.to_s)
  end

  def admin_bytes(bytes)
    return t("admin.crud.none") if bytes.nil?

    number_to_human_size(bytes.to_i)
  end

  def admin_cache_counts(ready, wanted)
    return t("admin.crud.none") if ready.nil? && wanted.nil?

    t("admin.stations.telemetry_cache_counts", ready: ready.to_i, wanted: wanted.to_i)
  end

  def admin_telemetry_disk_warning?(bytes, threshold: 1.gigabyte)
    bytes.present? && bytes.to_i < threshold
  end

  def admin_telemetry_error(text, length: 80)
    return t("admin.crud.none") if text.blank?

    truncated = truncate(text, length: length, omission: "…")
    tag.span(truncated, title: text, class: "font-mono text-xs break-all text-red-700")
  end
end
