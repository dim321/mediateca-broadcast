# frozen_string_literal: true

# Solid Queue builds the recurring schedule with RecurringTask.wrap(...).select(&:valid?).
# An unresolved `class:` is invalid and is dropped with no loud boot error; workers that
# still see old rows fail with SolidQueue::Job::ClassMissingError. Fail fast in production
# so a missing/renamed job cannot hide behind a silent skip.
Rails.application.config.after_initialize do
  next unless Rails.env.production?

  recurring = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml"))
  entries = recurring.fetch("production") { recurring.fetch(:production, {}) }
  missing = entries.filter_map do |_key, entry|
    class_name = entry["class"] || entry[:class]
    next if class_name.blank?

    class_name unless class_name.to_s.safe_constantize
  end

  raise "Solid Queue recurring job class missing: #{missing.join(', ')}" if missing.any?
end
