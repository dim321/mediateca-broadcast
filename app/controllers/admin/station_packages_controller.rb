# frozen_string_literal: true

module Admin
  class StationPackagesController < Admin::BaseController
    BUILDERS = {
      "v2" => Playlists::PackageFromPlaylists,
      "v3" => Playlists::PackageV3FromPlaylists
    }.freeze

    def show
      station = Station.find(params[:station_id])
      package = BUILDERS.fetch(params[:version]).call_serialized(station: station)
      render body: package.body, content_type: "application/json"
    end
  end
end
