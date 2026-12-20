# frozen_string_literal: true

module Admin
  class StationsController < Admin::BaseController
    PLAYLIST_NEAR_NOW_WINDOW = 30.minutes

    def index
      @q = Station.ransack(ransack_params)
      @q.sorts = "name asc" if @q.sorts.empty?
      @stations = @q.result.includes(:location).page(params[:page]).per(25)
    end

    def show
      @station = Station.includes(:location, screens: :broadcast_portrait).find(params[:id])
      @screens = @station.screens.sort_by { |screen| [ screen.name.downcase, screen.id ] }
      @playlist_date = playlist_date_for(@station)
      @playlist_screen = playlist_screen_for(@station)
      @show_full_playlist = ActiveModel::Type::Boolean.new.cast(params[:full_playlist])
      @playlist = @station.playlists.current.find_by(for_date: @playlist_date)
      @playlist_items = playlist_items_for_display(@playlist)
      @playlist_has_items = playlist_has_items?(@playlist)
      @telemetry = @station.telemetry_snapshot
      @screen_telemetry = @station.screen_telemetry_snapshots.includes(:screen).order(:screen_id)
      @agent_package = Playlists::PackageFromPlaylists.call(station: @station)
      @agent_config = Agent::ConfigBuilder.call(station: @station)
    end

    def regenerate_playlists
      @station = Station.find(params[:id])
      Playlists::EnqueueRegen.from_station(@station)
      redirect_to admin_station_path(@station), notice: t("admin.stations.regen_enqueued"), status: :see_other
    end

    def new
      @station = Station.new
      @configure_tv_monitor = false
      @station.build_tv_monitor
    end

    def create
      @station = Station.new(station_params)
      monitor = drafted_monitor(@station)
      if save_station(@station, monitor)
        redirect_to admin_station_path(@station), notice: t("admin.crud.created"), status: :see_other
      else
        render_station_form(:new, monitor)
      end
    end

    def edit
      @station = Station.find(params[:id])
      @configure_tv_monitor = @station.tv_monitor.present?
      @station.build_tv_monitor unless @station.tv_monitor
    end

    def update
      @station = Station.find(params[:id])
      @station.assign_attributes(station_params)
      monitor = drafted_monitor(@station)
      if save_station(@station, monitor)
        redirect_to admin_station_path(@station), notice: t("admin.crud.updated"), status: :see_other
      else
        render_station_form(:edit, monitor)
      end
    end

    def destroy
      @station = Station.find(params[:id])
      destroy_with_restriction(@station, admin_stations_path, notice: t("admin.crud.destroyed"))
    end

    private

    def station_params
      if action_name == "create"
        params.expect(station: [ :location_id, :name, :offline_cache_hours, :medium ])
      else
        params.expect(station: [ :location_id, :name, :offline_cache_hours ])
      end
    end

    def configure_tv_monitor?
      ActiveModel::Type::Boolean.new.cast(params.dig(:station, :configure_tv_monitor))
    end

    def tv_monitor_input
      raw = params.dig(:station, :tv_monitor)
      return {} unless raw.respond_to?(:permit)

      raw.permit(:health_interval_seconds, :auto_restart_when_not_playing, :telemetry_interval_seconds)
    end

    def drafted_monitor(station)
      return unless configure_tv_monitor?

      monitor = station.tv_monitor || station.build_tv_monitor
      monitor.assign_attributes(tv_monitor_input)
      monitor
    end

    def save_station(station, monitor)
      station_ok = station.valid?
      monitor_ok = monitor.nil? || monitor.valid?
      return false unless station_ok && monitor_ok

      Station.transaction do
        station.save!
        if monitor
          monitor.station = station
          monitor.save!
        else
          station.tv_monitor&.destroy!
        end
      end
      true
    end

    def render_station_form(template, monitor)
      @configure_tv_monitor = configure_tv_monitor?
      if monitor
        @station.association(:tv_monitor).target = monitor
      else
        @station.build_tv_monitor unless @station.tv_monitor
      end
      render template, status: :unprocessable_content
    end

    def playlist_date_for(station)
      Date.iso8601(params[:date].to_s)
    rescue Date::Error, ArgumentError
      Time.current.in_time_zone(station.location.time_zone).to_date
    end

    def playlist_screen_for(station)
      station.screens.find_by(id: params[:screen_id])
    end

    def playlist_items_scope(playlist)
      scope = playlist.items.includes(:media_asset, :screens).order(:position)
      return scope unless @playlist_screen

      scope.joins(:playlist_item_screens).where(playlist_item_screens: { screen_id: @playlist_screen.id })
    end

    def playlist_has_items?(playlist)
      return false unless playlist

      playlist_items_scope(playlist).exists?
    end

    def playlist_items_for_display(playlist)
      return [] unless playlist

      scope = playlist_items_scope(playlist)
      return scope.to_a if @show_full_playlist

      near_now_playlist_items(scope, playlist).to_a
    end

    def near_now_playlist_items(scope, playlist)
      anchor = playlist.broadcast_day_starts_at
      return scope.none unless anchor

      now = Time.current
      window_start_offset = ((now - PLAYLIST_NEAR_NOW_WINDOW) - anchor).to_i
      window_end_offset = ((now + PLAYLIST_NEAR_NOW_WINDOW) - anchor).to_i

      scope.where(
        "playlist_items.offset_seconds < ? AND playlist_items.offset_seconds + playlist_items.duration_seconds > ?",
        window_end_offset,
        window_start_offset
      )
    end
  end
end
