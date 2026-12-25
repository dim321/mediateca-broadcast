# frozen_string_literal: true

module Fleet
  # Deletes an orphan Hub screen when it is not network-registered and has no
  # active advertising order. Detaches playlist links and other restrict FKs
  # that would otherwise leave experimental offline screens undeletable.
  class DestroyScreen < BaseService
    Error = Class.new(StandardError)
    NetworkRegistered = Class.new(Error)
    ActiveOrderPresent = Class.new(Error)

    def initialize(screen:)
      @screen = screen
    end

    def call
      raise NetworkRegistered if screen.network_registered?
      raise ActiveOrderPresent if active_order_on_screen?

      station = screen.station

      Screen.transaction do
        detach_playlist_links!
        release_active_plans!
        detach_non_active_order_lines!
        PlayLog.where(screen_id: screen.id).delete_all
        BroadcastPointGroupMembership.where(screen_id: screen.id).delete_all
        screen.destroy!
      end

      Playlists::EnqueueRegen.from_station(station)
      screen
    end

    private

    attr_reader :screen

    def active_order_on_screen?
      AdvertisingOrderLine
        .joins(:advertising_order)
        .where(screen_id: screen.id)
        .merge(AdvertisingOrder.active)
        .exists?
    end

    def detach_playlist_links!
      dirty_current_playlists!
      PlaylistItemScreen.where(screen_id: screen.id).delete_all
    end

    def dirty_current_playlists!
      playlist_ids = Playlist.current
        .joins(items: :playlist_item_screens)
        .where(playlist_item_screens: { screen_id: screen.id })
        .distinct
        .pluck(:id)
      Playlist.where(id: playlist_ids).update_all(
        [ "fingerprint = NULL, version = version + 1, updated_at = ?", Time.current ]
      )
    end

    def release_active_plans!
      MediaPlan.active
        .joins(:media_plan_screens)
        .where(media_plan_screens: { screen_id: screen.id })
        .distinct
        .find_each do |plan|
          other_screens = plan.media_plan_screens.where.not(screen_id: screen.id).exists?
          if other_screens
            plan.media_plan_screens.where(screen_id: screen.id).delete_all
          else
            Airtime::Cancel.call(plan: plan, enqueue_regen: false)
          end
        end
    end

    def detach_non_active_order_lines!
      lines = AdvertisingOrderLine
        .joins(:advertising_order)
        .where(screen_id: screen.id)
        .where.not(advertising_orders: { status: AdvertisingOrder.statuses[:active] })

      lines.find_each do |line|
        line.media_plans.find_each do |plan|
          Airtime::Cancel.call(plan: plan, enqueue_regen: false) if plan.active?
        end
        line.media_plans.update_all(advertising_order_line_id: nil)
        line.destroy!
      end
    end
  end
end
