# frozen_string_literal: true

module Admin
  class SolidQueueController < Admin::BaseController
    def show
      @snapshot = SolidQueueStatus::Snapshot.call
    end
  end
end
