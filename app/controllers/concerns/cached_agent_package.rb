# frozen_string_literal: true

module CachedAgentPackage
  extend ActiveSupport::Concern

  private

  def render_cached_package(api_version)
    if request.if_none_match.present?
      validity = Playlists::PackageSnapshot.validity(station: current_station, api_version: api_version)
      if validity && !stale?(etag: validity.etag, template: false)
        set_package_cache_control
        return
      end
    end

    snapshot = Playlists::PackageSnapshot.call(station: current_station, api_version: api_version)
    package = Playlists::PackageSnapshot.serialized_package(station: current_station, snapshot: snapshot)
    if stale?(etag: package.etag, template: false)
      set_package_cache_control
      render json: package.body
    else
      set_package_cache_control
    end
  end

  def set_package_cache_control
    response.set_header("Cache-Control", "private, must-revalidate")
  end
end
