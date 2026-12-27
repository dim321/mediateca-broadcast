# frozen_string_literal: true

# Weekly operating hours stored as JSONB.
# Shape: { "mon" => [{ "start" => "09:00", "end" => "18:00" }], ... }
# Days: mon..sun. Empty hash / no windows => hours not configured.
module Location::OperatingHours
  DAY_KEYS = %w[mon tue wed thu fri sat sun].freeze
  TIME_FORMAT = /\A([01]\d|2[0-3]):[0-5]\d\z/

  def self.normalize(hours)
    return {} if hours.blank?

    hash = if hours.respond_to?(:to_unsafe_h)
      hours.to_unsafe_h
    elsif hours.respond_to?(:to_h)
      hours.to_h
    else
      {}
    end

    DAY_KEYS.index_with do |day|
      Array(hash[day] || hash[day.to_sym]).filter_map do |window|
        next unless window.respond_to?(:[])

        start_s = normalize_clock(window["start"] || window[:start])
        end_s = normalize_clock(window["end"] || window[:end])
        next if start_s.blank? || end_s.blank?

        { "start" => start_s, "end" => end_s }
      end
    end.reject { |_day, windows| windows.blank? }
  end

  def self.day_key_for(date)
    DAY_KEYS[date.wday.zero? ? 6 : date.wday - 1]
  end

  # Minutes of +hours+ open during the clock hour that contains +local_time+.
  # +local_time+ must already be in the wall-clock zone used for the weekly schedule.
  def self.minutes_in_hour(hours, local_time)
    hash = hours.is_a?(Hash) ? hours : {}
    return 0 if hash.blank?

    hour_start = local_time.change(min: 0, sec: 0)
    hour_end = hour_start + 1.hour
    day_windows(hash, local_time.to_date).sum do |window|
      overlap_minutes(window, hour_start, hour_end)
    end
  end

  def self.day_windows(hours, date)
    key = day_key_for(date)
    hash = hours.is_a?(Hash) ? hours : {}
    Array(hash[key] || hash[key.to_sym]).filter_map { |entry| normalized_window(entry) }
  end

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

  def self.day_bounds(hours, date, time_zone)
    windows = day_windows(hours, date)
    return if windows.empty?

    zone = time_zone.is_a?(ActiveSupport::TimeZone) ? time_zone : Time.find_zone!(time_zone)
    starts = windows.filter_map { |window| local_wall_clock(zone, date, window[:start]) }
    ends = windows.filter_map { |window| local_wall_clock(zone, date, window[:end]) }
    return if starts.empty? || ends.empty?

    { open: starts.min, close: ends.max }
  end

  def self.normalized_window(entry)
    return unless entry.is_a?(Hash)

    start_s = entry["start"] || entry[:start]
    end_s = entry["end"] || entry[:end]
    return unless start_s.to_s.match?(TIME_FORMAT) && end_s.to_s.match?(TIME_FORMAT)

    { start: start_s.to_s, end: end_s.to_s }
  end

  def self.local_wall_clock(zone, date, hhmm)
    hour, min = hhmm.split(":").map(&:to_i)
    dummy = Time.new(date.year, date.month, date.day, hour, min, 0)
    utc = zone.tzinfo.local_to_utc(dummy) { |periods| periods.min_by { |period| period.starts_at || Time.at(0) } }
    zone.at(utc)
  rescue TZInfo::PeriodNotFound
    nil
  end

  def self.compact_label(hours)
    hash = hours.is_a?(Hash) ? hours : {}
    serialized = DAY_KEYS.filter_map do |day|
      text = day_windows_text(hash, day)
      [ day, text ] if text.present?
    end
    return if serialized.empty?

    clusters = []
    serialized.each do |day, text|
      last = clusters.last
      if last && last[:text] == text && consecutive_day?(last[:days].last, day)
        last[:days] << day
      else
        clusters << { days: [ day ], text: text }
      end
    end

    clusters.map { |cluster| "#{day_range_label(cluster[:days])} #{cluster[:text]}" }.join("; ")
  end

  def self.normalize_clock(value)
    raw = value.to_s.strip
    return if raw.blank?

    raw[0, 5]
  end

  def self.day_windows_text(hours, day)
    windows = Array(hours[day] || hours[day.to_sym]).filter_map { |entry| normalized_window(entry) }
    windows.map { |window| "#{window[:start]}–#{window[:end]}" }.join(", ")
  end

  def self.consecutive_day?(left, right)
    DAY_KEYS.index(left).to_i + 1 == DAY_KEYS.index(right)
  end

  def self.day_range_label(days)
    names = days.map { |day| I18n.t("operating_hours.short_days.#{day}") }
    names.one? ? names.first : "#{names.first}–#{names.last}"
  end

  def self.overlap_minutes(window, hour_start, hour_end)
    win_start = parse_on_day(hour_start, window[:start])
    win_end = parse_on_day(hour_start, window[:end])
    return 0 if win_end <= win_start

    from = [ win_start, hour_start ].max
    to = [ win_end, hour_end ].min
    return 0 if to <= from

    ((to - from) / 60).to_i
  end

  def self.parse_on_day(day_time, hhmm)
    h, m = hhmm.split(":").map(&:to_i)
    day_time.change(hour: h, min: m, sec: 0)
  end
  private_class_method :normalize_clock, :day_windows_text, :consecutive_day?, :day_range_label,
    :overlap_minutes, :parse_on_day

  def operating_hours_configured?
    DAY_KEYS.any? { |day| windows_for(day).any? }
  end

  # Minutes of this schedule open during the clock hour that contains +local_time+.
  # +local_time+ must already be in the wall-clock zone used for the weekly schedule.
  def operating_minutes_in_hour(local_time)
    return 0 unless operating_hours_configured?

    Location::OperatingHours.minutes_in_hour(operating_hours, local_time)
  end

  private

  def windows_for(day)
    raw = operating_hours.is_a?(Hash) ? operating_hours[day] || operating_hours[day.to_sym] : nil
    Array(raw).filter_map { |entry| Location::OperatingHours.normalized_window(entry) }
  end

  def operating_hours_shape
    return if operating_hours.blank?
    return errors.add(:operating_hours, :invalid) unless operating_hours.is_a?(Hash)

    operating_hours.each do |day, windows|
      unless DAY_KEYS.include?(day.to_s)
        errors.add(:operating_hours, :invalid)
        break
      end

      Array(windows).each do |window|
        next if window.is_a?(Hash) &&
          (window["start"] || window[:start]).to_s.match?(TIME_FORMAT) &&
          (window["end"] || window[:end]).to_s.match?(TIME_FORMAT)

        errors.add(:operating_hours, :invalid)
        break
      end
    end
  end
end
