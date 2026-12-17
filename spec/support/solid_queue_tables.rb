# frozen_string_literal: true

# Production keeps Solid Queue tables in a separate queue DB (db/queue_schema.rb).
# Test/dev use the primary connection unless solid_queue.connects_to is set, so load
# those tables into the test primary DB once for status specs.
module SolidQueueTables
  module_function

  def ensure!
    connection = ActiveRecord::Base.connection
    return if connection.table_exists?("solid_queue_jobs")

    load Rails.root.join("db/queue_schema.rb")
  end
end

RSpec.configure do |config|
  config.before(:suite) do
    SolidQueueTables.ensure!
  end
end
