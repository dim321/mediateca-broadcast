# frozen_string_literal: true

module Api
  module Agent
    module V3
      class PackagesController < Api::Agent::V1::BaseController
        include CachedAgentPackage

        def show
          render_cached_package("v3")
        end
      end
    end
  end
end
