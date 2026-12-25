# frozen_string_literal: true

module Admin
  class StationPackagesController < Admin::BaseController
    API_VERSIONS = %w[v2 v3].freeze

    def show
      station = Station.find(params[:station_id])
      api_version = params[:version]
      raise ActionController::RoutingError, "unknown package version" unless API_VERSIONS.include?(api_version)

      snapshot = Playlists::PackageSnapshot.call(station: station, api_version: api_version)
      package = Playlists::PackageSnapshot.serialized_package(station: station, snapshot: snapshot)
      render body: package.body, content_type: "application/json"
    end
  end
end
