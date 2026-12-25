# frozen_string_literal: true

module Api
  module Agent
    module V2
      class PackagesController < Api::Agent::V1::BaseController
        include CachedAgentPackage

        def show
          render_cached_package("v2")
        end
      end
    end
  end
end
