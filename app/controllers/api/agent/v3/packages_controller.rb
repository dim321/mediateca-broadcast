# frozen_string_literal: true

module Api
  module Agent
    module V3
      class PackagesController < Api::Agent::V1::BaseController
        def show
          validity = ::Playlists::PackageSnapshot.validity(station: current_station, api_version: "v3")
          if validity && !stale?(etag: validity.etag, template: false)
            set_package_cache_control
            return
          end

          snapshot = ::Playlists::PackageSnapshot.call(station: current_station, api_version: "v3")
          package = ::Playlists::PackageSnapshot.serialized_package(station: current_station, snapshot: snapshot)
          if stale?(etag: package.etag, template: false)
            set_package_cache_control
            render json: package.body
          else
            set_package_cache_control
          end
        end

        private

        def set_package_cache_control
          response.set_header("Cache-Control", "private, must-revalidate")
        end
      end
    end
  end
end
