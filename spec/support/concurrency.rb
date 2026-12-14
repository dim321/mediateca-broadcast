# frozen_string_literal: true

# Concurrent PG examples need real commits (no transactional fixtures) + cleanup.
# Threads must not hold pool checkouts while waiting on a barrier — with the
# default max_connections (5), six blocked checkouts starve the pool.
module ConcurrentActiveRecord
  def max_workers
    [ ActiveRecord::Base.connection_pool.size - 1, 1 ].max
  end

  # Runs +work+ for each item on its own thread. Barrier sync happens before
  # checkout so waiting threads do not pin pool connections.
  def map_barrier(items)
    ready = Queue.new
    go = Queue.new
    outcomes = Queue.new

    threads = items.map do |item|
      Thread.new do
        ready << true
        go.pop
        ActiveRecord::Base.connection_pool.with_connection do
          outcomes << [ :ok, yield(item) ]
        rescue StandardError => e
          outcomes << [ :err, e ]
        end
      end
    end

    items.size.times { ready.pop }
    items.size.times { go << true }
    threads.each(&:join)

    Array.new(items.size) { outcomes.pop }
  end
end

RSpec.configure do |config|
  config.include ConcurrentActiveRecord, :concurrency

  config.around(:each, :concurrency) do |example|
    previous = use_transactional_tests
    self.use_transactional_tests = false
    example.run
  ensure
    self.use_transactional_tests = previous
    conn = ActiveRecord::Base.connection
    tables = %w[
      media_plans
      airtime_bookings
      advertising_order_line_days
      advertising_order_lines
      advertising_orders
      profiles
      directory_business_spheres
      broadcast_point_group_memberships
      broadcast_point_groups
      rotation_items
      service_themes
      rotations
      media_assets
      users
      organizations
      screen_tags
      tags
      screens
      stations
      locations
      active_storage_attachments
      active_storage_blobs
      active_storage_variant_records
      play_logs
    ].select { |name| conn.data_source_exists?(name) }

    conn.execute("TRUNCATE #{tables.join(', ')} RESTART IDENTITY CASCADE") if tables.any?
  end
end
