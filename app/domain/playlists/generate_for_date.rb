# frozen_string_literal: true

module Playlists
  class GenerateForDate < BaseService
    Result = Data.define(:playlist, :warnings, :skipped)

    def initialize(station:, for_date:)
      @station = station
      @for_date = for_date.to_date
      @warnings = []
    end

    def call
      ApplicationRecord.transaction do
        StationDateLock.call(station: station)
        screens = load_screens
        ensure_portraits!(screens)
        return Result.new(playlist: nil, warnings: [], skipped: :missing_portrait) if screens.none? { |screen| screen.broadcast_portrait }

        fingerprint = Fingerprint.call(station: station, for_date: for_date)
        current = Playlist.current.find_by(station: station, for_date: for_date)
        if current&.fingerprint == fingerprint
          return Result.new(playlist: current, warnings: [], skipped: nil)
        end

        entries = build_entries(screens)
        playlist = persist(current, fingerprint, entries)
        enqueue_today_sync!(playlist)
        Result.new(playlist: playlist, warnings: warnings.uniq, skipped: nil)
      end
    end

    private

    attr_reader :station, :for_date, :warnings, :anchor

    def load_screens
      station.screens.order(:id).includes(:broadcast_portrait).to_a
    end

    def ensure_portraits!(screens)
      screens.each do |screen|
        next if screen.broadcast_portrait

        Portraits::CopyTemplate.call(screen: screen)
        screen.reload_broadcast_portrait
      end
    end

    def build_entries(screens)
      window_starts = screens.flat_map { |screen| operating_windows(screen).map { |window| window[:start] } }
      if window_starts.empty?
        @anchor = zone.local(for_date.year, for_date.month, for_date.day)
        return []
      end

      @anchor = window_starts.min
      emissions = screens.flat_map { |screen| emissions_for_screen(screen) }
      merge_emissions(emissions)
    end

    def enqueue_today_sync!(playlist)
      location = station.location
      today = Time.current.in_time_zone(location.time_zone).to_date
      return unless playlist.for_date == today
      return unless Location::OperatingHours.open_at?(
        location.operating_hours, Time.current, location.time_zone
      )

      Agent::Commands::EnqueueStation.call(station: station, type: "sync_package")
    end

    def persist(current, fingerprint, entries)
      positioned = entries.each_with_index.map { |entry, index| entry.merge(position: index + 1) }
      current&.update_columns(status: Playlist.statuses.fetch("superseded"))
      playlist = station.playlists.create!(
        for_date: for_date,
        version: current ? current.version + 1 : 1,
        status: "current",
        generated_at: Time.current,
        broadcast_day_starts_at: anchor,
        fingerprint: fingerprint,
        etag: Digest::SHA256.hexdigest(JSON.generate(etag_payload(positioned)))
      )
      insert_items!(playlist, positioned)
      playlist.items.includes(:screens, media_asset: [ { file_attachment: :blob }, { broadcast_file_attachment: :blob } ]).load
      playlist.update!(timeline_slots: Agent::ScreenTimelines.slots_by_screen_id(playlist))
      playlist
    end

    def insert_items!(playlist, entries)
      return if entries.empty?

      now = Time.current
      inserted = PlaylistItem.insert_all!(entries.map { |entry| item_attributes(playlist, entry, now) }, returning: %w[id position])
      ids = inserted.rows.to_h { |id, position| [ position, id ] }
      screen_rows = entries.flat_map do |entry|
        entry[:screen_ids].map do |screen_id|
          { playlist_item_id: ids.fetch(entry[:position]), screen_id: screen_id, created_at: now, updated_at: now }
        end
      end
      PlaylistItemScreen.insert_all!(screen_rows) if screen_rows.any?
    end

    def item_attributes(playlist, entry, now)
      {
        playlist_id: playlist.id,
        position: entry[:position],
        media_asset_id: entry[:media_asset_id],
        offset_seconds: entry[:offset_seconds],
        duration_seconds: entry[:duration_seconds],
        duration_ms: entry[:duration_ms],
        offset_ms: entry[:offset_ms],
        source_kind: entry[:source_kind],
        media_plan_id: entry[:media_plan_id],
        created_at: now,
        updated_at: now
      }
    end

    def etag_payload(entries)
      entries.map do |entry|
        {
          position: entry[:position],
          media_asset_id: entry[:media_asset_id],
          offset_seconds: entry[:offset_seconds],
          duration_seconds: entry[:duration_seconds],
          source_kind: entry[:source_kind],
          media_plan_id: entry[:media_plan_id],
          screen_ids: entry[:screen_ids].sort
        }
      end
    end

    def emissions_for_screen(screen)
      portrait = screen.broadcast_portrait
      return [] unless portrait

      windows = operating_windows(screen)
      return [] if windows.empty?

      pickers = {}
      cycle_index = 0
      cycle = cycle_blocks(portrait)
      timed = timed_slot_events(portrait)
      slots = build_slots(windows, screen, portrait)
      scheduled, packed_until_ms = day_bound_welcome_emissions(screen, portrait, windows, pickers)
      opening = windows.first[:start]
      scheduled += slots.flat_map do |slot_start, slot_end, index, count, covering|
        wall_ms = offset_ms(slot_start)
        emit_ms = slot_start == opening ? packed_until_ms : [ wall_ms, packed_until_ms ].max
        next [] if emit_ms >= window_end_ms_for(windows, slot_start)

        covering_at_emit = plans_active_at(covering, emit_ms)
        matching = timed
          .select { |event| slot_start <= event[:at] && event[:at] < slot_end }
          .map { |event| event[:block] }
          .sort_by(&:position)
        items = if matching.any?
          cycle_index += 1 if cycle.any?
          matching.flat_map { |block| emit_timed_slot_block(block, screen, portrait, emit_ms, pickers) }
        elsif Playlists::HourGrid.catalog_frequencies(covering).any?
          emit_beat_slot(screen, portrait, emit_ms, index, count, covering_at_emit, pickers)
        elsif cycle.empty?
          []
        else
          block = cycle[cycle_index % cycle.size]
          cycle_index += 1
          emit_cycle_block(block, screen, portrait, emit_ms, pickers)
        end
        packed_until_ms = packed_end_ms(items, packed_until_ms)
        items
      end
      scheduled = fill_neutral_gaps(scheduled, screen, portrait, windows, pickers)
      scheduled + day_bound_close_emissions(screen, portrait, windows, pickers, scheduled)
    end

    def emit_timed_slot_block(block, screen, portrait, emit_ms, pickers)
      if block.insertion?
        emit_insertion(block, screen, portrait, emit_ms, pickers)
      else
        pick = take_from_block(block, screen, pickers, min_seconds: nil)
        return [ emission(pick, screen, emit_ms, "service") ] if pick

        warn_once("service timed block #{block.kind} has no eligible clips")
        []
      end
    end

    def emit_insertion(block, screen, portrait, emit_ms, pickers)
      pick = take_from_block(block, screen, pickers, min_seconds: portrait.neutral_min_seconds)
      return [ emission(pick, screen, emit_ms, "insertion") ] if pick

      warn_once("insertion rotation #{block.rotation_id} has no eligible clips")
      []
    end

    def emit_cycle_block(block, screen, portrait, emit_ms, pickers)
      case block.kind
      when "commercial"
        emit_commercial(screen, portrait, emit_ms, pickers)
      when "filler"
        []
      when "service_header_start", "service_header_end"
        emit_service_cycle(block, screen, emit_ms, pickers)
      else
        []
      end
    end

    def emit_commercial(screen, portrait, emit_ms, pickers)
      plans = occupying_plans_for(screen, time_at_ms(emit_ms))
      return emit_commercial_fallback(portrait) if plans.empty?

      if plans.one? && plans.first.advertising_order_line_id.nil?
        return emit_single_plan_commercial(plans.first, screen, portrait, emit_ms, pickers)
      end

      emit_mixed_commercial(plans, screen, portrait, emit_ms, pickers)
    end

    def emit_single_plan_commercial(plan, screen, portrait, emit_ms, pickers)
      clips = commercial_clips(plan, screen, pickers)
      return [] if clips.empty?

      wrap_commercial_emissions(plan.commercial?, screen, portrait, emit_ms, pickers) do |offset|
        clips.map do |clip|
          item = emission(clip, screen, offset, "media_plan", media_plan_id: plan.id)
          offset += packing_duration_ms(clip)
          item
        end
      end
    end

    def emit_beat_slot(screen, portrait, emit_ms, index, slot_count, covering, pickers)
      hitters = covering.select { |plan| Playlists::HourGrid.catalog_hit?(plan, index, slot_count) }
      extras = covering.select do |plan|
        plan.commercial? && plan.shows_per_hour.present? && !Playlists::HourGrid.catalog_frequency?(plan.shows_per_hour)
      end
      players = hitters + extras
      return emit_commercial_fallback(portrait) if players.empty?

      emit_mixed_commercial(players, screen, portrait, emit_ms, pickers, clips_per_plan: 1)
    end

    def emit_mixed_commercial(plans, screen, portrait, emit_ms, pickers, clips_per_plan: nil)
      remaining = portrait.max_commercial_in_row
      batches = []
      plans.each do |plan|
        break if remaining <= 0

        per_plan = clips_per_plan || commercial_clip_count(plan, portrait)
        count = [ per_plan, remaining ].min
        next if count < 1

        clips = commercial_clips(plan, screen, pickers, count: count)
        next if clips.empty?

        remaining -= clips.size
        batches << [ plan, clips ]
      end
      return [] if batches.empty?

      wrap_commercial_emissions(plans.any?(&:commercial?), screen, portrait, emit_ms, pickers) do |offset|
        round_robin_plan_clips(batches).map do |plan, clip|
          item = emission(clip, screen, offset, "media_plan", media_plan_id: plan.id)
          offset += packing_duration_ms(clip)
          item
        end
      end
    end

    def wrap_commercial_emissions(wrap, screen, portrait, emit_ms, pickers)
      offset = emit_ms
      items = []
      if wrap
        header_blocks(portrait, "service_header_start").each do |block|
          pick = take_from_block(block, screen, pickers, min_seconds: nil)
          if pick
            items << emission(pick, screen, offset, "service")
            offset += packing_duration_ms(pick)
          else
            warn_once("service header start has no eligible clips")
          end
        end
      end
      items.concat(yield(offset))
      if items.any?
        last = items.last
        offset = last[:offset_ms] + last[:duration_ms]
      end
      if wrap
        header_blocks(portrait, "service_header_end").each do |block|
          pick = take_from_block(block, screen, pickers, min_seconds: nil)
          if pick
            items << emission(pick, screen, offset, "service")
            offset += packing_duration_ms(pick)
          else
            warn_once("service header end has no eligible clips")
          end
        end
      end
      items
    end

    def round_robin_plan_clips(batches)
      queues = batches.map { |plan, clips| clips.map { |clip| [ plan, clip ] } }
      interleaved = []
      loop do
        progressed = false
        queues.each do |queue|
          pair = queue.shift
          next unless pair

          interleaved << pair
          progressed = true
        end
        break unless progressed
      end
      interleaved
    end

    def emit_commercial_fallback(portrait)
      return [] if cycle_blocks(portrait).any?(&:filler?)

      warn_once("no occupying plan and no filler block")
      []
    end

    def fill_neutral_gaps(emissions, screen, portrait, windows, pickers)
      block = cycle_blocks(portrait).find(&:filler?)
      return emissions unless block

      extras = []
      occupied = merged_ranges(emissions)
      windows.each do |window|
        cursor = offset_ms(window[:start])
        finish = offset_ms(window[:end])
        next if finish <= cursor

        occupied.each do |start_at, end_at|
          next if end_at <= cursor
          break if start_at >= finish

          pack_neutral_gap(extras, block, screen, portrait, pickers, cursor, start_at) if start_at > cursor
          cursor = [ end_at, cursor ].max
          break if cursor >= finish
        end
        pack_neutral_gap(extras, block, screen, portrait, pickers, cursor, finish) if cursor < finish
      end
      emissions + extras
    end

    def merged_ranges(emissions)
      emissions
        .map { |entry| [ entry[:offset_ms], entry[:offset_ms] + entry[:duration_ms] ] }
        .sort_by(&:first)
        .each_with_object([]) do |(start_at, end_at), merged|
          if merged.empty? || start_at > merged.last[1]
            merged << [ start_at, end_at ]
          else
            merged.last[1] = [ merged.last[1], end_at ].max
          end
        end
    end

    def pack_neutral_gap(extras, block, screen, portrait, pickers, from, to)
      window = to - from
      return if window < portrait.neutral_min_seconds * 1000

      catalog = neutral_catalog(pickers, block, screen, portrait)
      if catalog.empty?
        warn_once("filler rotation #{block.rotation_id} has no eligible clips")
        return
      end

      NeutralGapFill.call(clips: catalog, window_ms: window).each do |pick|
        extras << emission(pick, screen, from, "filler")
        from += packing_duration_ms(pick)
      end
    end

    def neutral_catalog(pickers, block, screen, portrait)
      return [] if block.rotation.nil?

      key = [ :neutral_catalog, screen.id, block.rotation_id, portrait.neutral_min_seconds ]
      pickers[key] ||= NeutralPicker.new(
        rotation: block.rotation,
        strategy: block.pick_strategy.presence || "sequential",
        station: station,
        for_date: for_date,
        min_seconds: portrait.neutral_min_seconds
      ).eligible_picks
    end

    def emit_service_cycle(block, screen, emit_ms, pickers)
      pick = take_from_block(block, screen, pickers, min_seconds: nil)
      return [ emission(pick, screen, emit_ms, "service") ] if pick

      warn_once("service header block has no eligible clips")
      []
    end

    def commercial_clips(plan, screen, pickers, count: nil)
      picker = picker_for(pickers, screen, plan.rotation, "sequential", min_seconds: nil)
      clips = picker.take(count || commercial_clip_count(plan, screen.broadcast_portrait))
      if clips.empty?
        warn_once("media plan #{plan.id} rotation has no eligible clips")
        return []
      end

      clips
    end

    def commercial_clip_count(plan, portrait)
      return 1 if plan.shows_per_hour.nil?

      n = portrait.hour_slot_count
      [ (plan.shows_per_hour.to_f / n).ceil.to_i, portrait.max_commercial_in_row ].min
    end

    def take_from_block(block, screen, pickers, min_seconds:)
      return if block.rotation.nil?

      strategy = block.pick_strategy.presence || "sequential"
      picker_for(pickers, screen, block.rotation, strategy, min_seconds: min_seconds).take(1).first
    end

    def picker_for(pickers, screen, rotation, strategy, min_seconds:)
      key = [ screen.id, rotation.id, strategy, min_seconds ]
      pickers[key] ||= NeutralPicker.new(
        rotation: rotation,
        strategy: strategy,
        station: station,
        for_date: for_date,
        min_seconds: min_seconds
      )
    end

    def emission(pick, screen, time_or_offset, source_kind, media_plan_id: nil)
      offset_ms = time_or_offset.is_a?(Integer) ? time_or_offset : offset_ms(time_or_offset)
      duration_ms = packing_duration_ms(pick)
      {
        media_asset_id: pick[:media_asset].id,
        duration_ms: duration_ms,
        offset_ms: offset_ms,
        duration_seconds: [ duration_ms / 1000, 1 ].max,
        offset_seconds: offset_ms / 1000,
        source_kind: source_kind,
        media_plan_id: media_plan_id,
        screen_ids: [ screen.id ]
      }
    end

    def merge_emissions(emissions)
      emissions
        .group_by { |entry| [ entry[:offset_ms], entry[:media_asset_id], entry[:source_kind], entry[:media_plan_id] ] }
        .map do |_key, rows|
          rows.first.merge(screen_ids: rows.flat_map { |row| row[:screen_ids] }.uniq.sort)
        end
        .sort_by { |entry| [ entry[:offset_ms], entry[:source_kind].to_s, entry[:media_asset_id] ] }
    end

    def occupying_plans_for(screen, instant)
      occupying_plans.select do |plan|
        plan_covers_screen?(plan, screen) && plan_active_at?(plan, instant)
      end
    end

    def plans_active_at(plans, emit_ms)
      instant = time_at_ms(emit_ms)
      plans.select { |plan| plan_active_at?(plan, instant) }
    end

    def plan_active_at?(plan, instant)
      plan.starts_at <= instant && instant < plan.ends_at
    end

    def plan_covers_screen?(plan, screen)
      plan.media_plan_screens.any? { |row| row.screen_id == screen.id } ||
        Array(plan.broadcast_point_group&.screens).any? { |member| member.id == screen.id }
    end

    def occupying_plans
      @occupying_plans ||= Fingerprint.occupying_plans(station: station, for_date: for_date)
    end

    def timed_slot_events(portrait)
      portrait.blocks.sort_by(&:position).filter_map do |block|
        next unless timed_slot_block?(block)

        tod = block.time_of_day
        next unless tod

        at = local_wall_clock(tod.hour, tod.min)
        next unless at

        { block: block, at: at }
      end
    end

    def timed_slot_block?(block)
      return true if block.insertion?
      return false unless block.service_welcome? || block.service_close?

      block.time_of_day.present?
    end

    def cycle_blocks(portrait)
      portrait.blocks.sort_by(&:position).reject do |block|
        block.insertion? || block.service_welcome? || block.service_close?
      end
    end

    def day_bound_welcome_emissions(screen, portrait, windows, pickers)
      cursor_ms = offset_ms(windows.first[:start])
      emissions = []
      header_blocks(portrait, "service_welcome").reject { |block| block.time_of_day.present? }.each do |block|
        pick = take_from_block(block, screen, pickers, min_seconds: nil)
        if pick
          emissions << emission(pick, screen, cursor_ms, "service")
          cursor_ms += packing_duration_ms(pick)
        else
          warn_once("service welcome has no eligible clips")
        end
      end
      [ emissions, cursor_ms ]
    end

    def day_bound_close_emissions(screen, portrait, windows, pickers, scheduled)
      close_ms = offset_ms(windows.last[:end])
      packed_until_ms = packed_end_ms(scheduled, close_ms)
      close_offset_ms = [ close_ms, packed_until_ms ].max
      emissions = []
      header_blocks(portrait, "service_close").reject { |block| block.time_of_day.present? }.each do |block|
        pick = take_from_block(block, screen, pickers, min_seconds: nil)
        if pick
          emissions << emission(pick, screen, close_offset_ms, "service")
          close_offset_ms += packing_duration_ms(pick)
        else
          warn_once("service close has no eligible clips")
        end
      end
      emissions
    end

    def header_blocks(portrait, kind)
      portrait.blocks.sort_by(&:position).select { |block| block.kind == kind }
    end

    def operating_windows(screen)
      Location::OperatingHours.day_windows(screen.effective_operating_hours, for_date).filter_map do |window|
        win_start = parse_hhmm(window[:start])
        win_end = parse_hhmm(window[:end])
        next if win_start.nil? || win_end.nil? || win_end <= win_start

        { start: win_start, end: win_end }
      end.sort_by { |window| window[:start] }
    end

    def build_slots(windows, screen, portrait)
      windows.flat_map do |window|
        hour = window[:start].change(min: 0, sec: 0)
        slots = []
        while hour < window[:end]
          hour_end = hour + 3600
          covering = occupying_plans.select do |plan|
            plan_covers_screen?(plan, screen) && plan.starts_at < hour_end && plan.ends_at > hour
          end
          count = Playlists::HourGrid.slot_count(portrait: portrait, occupying_plans: covering)
          step = 3600 / count
          count.times do |index|
            slot_start = hour + (step * index)
            slot_end = slot_start + step
            next if slot_end <= window[:start] || slot_start >= window[:end]

            clipped_start = slot_start < window[:start] ? window[:start] : slot_start
            clipped_end = slot_end > window[:end] ? window[:end] : slot_end
            slots << [ clipped_start, clipped_end, index, count, covering ]
          end
          hour = hour_end
        end
        slots
      end
    end

    def parse_hhmm(value)
      hour, min = value.to_s.split(":").map(&:to_i)
      local_wall_clock(hour, min)
    end

    def local_wall_clock(hour, min)
      dummy = Time.new(for_date.year, for_date.month, for_date.day, hour, min, 0)
      utc = zone.tzinfo.local_to_utc(dummy) { |periods| periods.min_by { |period| period.starts_at || Time.at(0) } }
      zone.at(utc)
    rescue TZInfo::PeriodNotFound
      nil
    end

    def offset_ms(time)
      ((time - anchor) * 1000).round
    end

    def window_end_ms_for(windows, slot_start)
      window = windows.find { |entry| entry[:start] <= slot_start && slot_start < entry[:end] }
      offset_ms(window[:end])
    end

    def time_at_ms(offset)
      anchor + Rational(offset, 1000)
    end

    def packing_duration_ms(pick)
      pick[:duration_ms].presence || pick[:duration_seconds].to_i * 1000
    end

    def packed_end_ms(items, packed_until_ms)
      items.reduce(packed_until_ms) do |latest, item|
        [ latest, item[:offset_ms] + item[:duration_ms] ].max
      end
    end

    def zone
      @zone ||= Time.find_zone!(station.location.time_zone)
    end

    def warn_once(message)
      warnings << message unless warnings.include?(message)
    end
  end
end
