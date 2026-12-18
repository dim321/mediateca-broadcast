# frozen_string_literal: true

# Host-owned Solid Queue entry for DB dumps.
#
# ops_backups ships OpsBackups::BackupDbJob inside an isolated engine. Solid Queue
# resolves recurring classes with String#safe_constantize; when that returns nil the
# worker records SolidQueue::Job::ClassMissingError and the scheduler's
# RecurringTask.valid? filter can silently drop the task. Keeping the Active Job
# class in app/jobs guarantees it is on the application eager-load/autoload paths.
class DatabaseBackupJob < ApplicationJob
  queue_as :operations

  # Mirrors OpsBackups::BackupDbJob#perform so recurring.yml args stay compatible.
  # @param options [Hash]
  # @option options [Array<String>] :exclude_tables
  # @option options [String] :tag
  # @option options [String] :cleanup short policy name, e.g. "retain_tiered"
  def perform(options = {})
    options = options.to_h.symbolize_keys
    exclude_tables = options[:exclude_tables] || []
    tag = options[:tag] || (exclude_tables.empty? ? "db_pg_full" : "db_pg_partial")
    cleanup = options[:cleanup]

    require "open3"

    Rails.logger.info "Performing backup with tag: #{tag} and exclude_tables: #{exclude_tables}"
    OpsBackups::Backup.new.db_pg_backup(exclude_tables:, tag:)
    OpsBackups::Backup.public_send("#{cleanup}_cleanup_policy", tag:) if cleanup.present?
  end
end
