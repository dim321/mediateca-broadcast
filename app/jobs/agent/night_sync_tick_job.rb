# frozen_string_literal: true

module Agent
  class NightSyncTickJob < ApplicationJob
    queue_as :default

    def perform
      NightSync.enqueue_closed_stations!
      NightSync.tick!
    end
  end
end
