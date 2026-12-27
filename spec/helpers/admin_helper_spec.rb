# frozen_string_literal: true

require "rails_helper"

RSpec.describe AdminHelper, type: :helper do
  def section_item_keys(key)
    helper.admin_nav_sections.find { |entry| entry[:key] == key }.fetch(:items).map { |item| item[:key] }
  end

  def ungrouped_item_keys
    helper.admin_nav_sections.flat_map { |section|
      next [] if section[:key].present?

      section[:items].map { |item| item[:key] }
    }
  end

  describe "#admin_nav_sections" do
    it "groups advertising orders under orders" do
      expect(section_item_keys(:orders)).to eq(%i[advertising_orders])
    end

    it "groups organizations and users under clients" do
      expect(section_item_keys(:clients)).to eq(%i[organizations users])
    end

    it "groups fleet resources under the screen fleet" do
      expect(section_item_keys(:screen_fleet)).to eq(
        %i[locations stations broadcast_portraits screens broadcast_point_groups screen_tags broadcast_point_group_memberships]
      )
    end

    it "lists media assets under the media library" do
      expect(section_item_keys(:media_library)).to eq(%i[media_assets])
    end

    it "groups business spheres and tags under directories" do
      expect(section_item_keys(:directories)).to eq(%i[business_spheres tags])
    end

    it "keeps remaining nav items outside named groups" do
      expect(ungrouped_item_keys).to eq(%i[play_logs solid_queue])
    end
  end

  describe "#admin_advertising_order_status_class" do
    it "colors active, rejected, draft, and cancelled" do
      expect(helper.admin_advertising_order_status_class("active")).to include("bg-green-100")
      expect(helper.admin_advertising_order_status_class("rejected")).to include("bg-red-100")
      expect(helper.admin_advertising_order_status_class("draft")).to include("bg-yellow-100")
      expect(helper.admin_advertising_order_status_class("cancelled")).to include("bg-orange-100")
    end

    it "colors pending moderation blue and completed purple" do
      expect(helper.admin_advertising_order_status_class("pending_moderation")).to include("bg-blue-100")
      expect(helper.admin_advertising_order_status_class("completed")).to include("bg-purple-100")
    end

    it "renders a colored status badge" do
      order = instance_double(AdvertisingOrder, status: "active")
      allow(helper).to receive(:admin_enum_label).with(order, :status).and_return("Активен")

      badge = helper.admin_advertising_order_status_badge(order)

      expect(badge).to include("bg-green-100")
      expect(badge).to include("Активен")
    end
  end

  describe "#admin_nav_section_active?" do
    it "is true when a grouped item is current" do
      allow(helper).to receive(:controller_path).and_return("admin/advertising_orders")
      section = helper.admin_nav_sections.find { |entry| entry[:key] == :orders }

      expect(helper.admin_nav_section_active?(section)).to be true
    end

    it "is false when another section is current" do
      allow(helper).to receive(:controller_path).and_return("admin/organizations")
      section = helper.admin_nav_sections.find { |entry| entry[:key] == :orders }

      expect(helper.admin_nav_section_active?(section)).to be false
    end
  end

  describe "#admin_nav_group_icon" do
    it "renders an svg for each named nav group" do
      %i[orders clients screen_fleet media_library service_library directories].each do |key|
        icon = helper.admin_nav_group_icon(key)

        expect(icon).to include("<svg")
        expect(icon).to include('viewBox="0 0 20 20"')
        expect(icon).to include("<path")
      end
    end

    it "returns nil for an unknown group" do
      expect(helper.admin_nav_group_icon(:unknown)).to be_nil
    end
  end

  describe "#admin_uptime" do
    it "formats seconds under one minute" do
      expect(helper.admin_uptime(0)).to eq(I18n.t("admin.stations.uptime_seconds", count: 0))
      expect(helper.admin_uptime(59)).to eq(I18n.t("admin.stations.uptime_seconds", count: 59))
    end

    it "formats whole minutes and hours" do
      expect(helper.admin_uptime(60)).to eq(I18n.t("admin.stations.uptime_minutes", count: 1))
      expect(helper.admin_uptime(3600)).to eq(I18n.t("admin.stations.uptime_hours", count: 1))
      expect(helper.admin_uptime(3661)).to eq(
        "#{I18n.t("admin.stations.uptime_hours", count: 1)} #{I18n.t("admin.stations.uptime_minutes", count: 1)}"
      )
    end
  end

  describe "#admin_telemetry_stale?" do
    let(:now) { Time.utc(2026, 12, 4, 12, 0, 0) }

    it "is false within the threshold window" do
      expect(
        helper.admin_telemetry_stale?(now - 179.seconds, interval_seconds: 60, now: now, threshold_factor: 3)
      ).to be false
    end

    it "is true past three intervals" do
      expect(
        helper.admin_telemetry_stale?(now - 181.seconds, interval_seconds: 60, now: now, threshold_factor: 3)
      ).to be true
    end
  end

  describe "#admin_station_poll_stale?" do
    let(:now) { Time.utc(2026, 12, 4, 12, 0, 0) }

    it "is true when last_command_poll_at is blank" do
      expect(helper.admin_station_poll_stale?(nil, now: now)).to be true
    end

    it "is false at 179 seconds" do
      expect(helper.admin_station_poll_stale?(now - 179.seconds, now: now)).to be false
    end

    it "is true at 181 seconds" do
      expect(helper.admin_station_poll_stale?(now - 181.seconds, now: now)).to be true
    end
  end

  describe "#admin_telemetry_url" do
    it "truncates long urls and keeps the full value in title" do
      url = "http://192.168.33.1:8091/#{'a' * 80}"

      html = helper.admin_telemetry_url(url, length: 40)

      expect(html).to include("title=\"#{url}\"")
      expect(html).to include("…")
    end
  end

  describe "#admin_telemetry_show_wakefulness?" do
    it "hides the column when every row is blank" do
      rows = [ instance_double(ScreenTelemetrySnapshot, wakefulness: ""), instance_double(ScreenTelemetrySnapshot, wakefulness: nil) ]

      expect(helper.admin_telemetry_show_wakefulness?(rows)).to be false
    end

    it "shows the column when any row reports a value" do
      rows = [ instance_double(ScreenTelemetrySnapshot, wakefulness: ""), instance_double(ScreenTelemetrySnapshot, wakefulness: "Awake") ]

      expect(helper.admin_telemetry_show_wakefulness?(rows)).to be true
    end
  end

  describe "#admin_device_kind_label" do
    it "renders localized labels" do
      expect(helper.admin_device_kind_label("tv")).to eq(I18n.t("enums.screen.device_kind.tv"))
      expect(helper.admin_device_kind_label("mediabox")).to eq(I18n.t("enums.screen.device_kind.mediabox"))
      expect(helper.admin_device_kind_label(nil)).to eq(I18n.t("admin.crud.none"))
    end
  end

  describe "#admin_bytes" do
    it "formats bytes or none" do
      expect(helper.admin_bytes(nil)).to eq(I18n.t("admin.crud.none"))
      expect(helper.admin_bytes(1024)).to match(/КБ|KB|KiB|kB/i)
    end
  end

  describe "#admin_telemetry_disk_warning?" do
    it "warns under 1 GiB" do
      expect(helper.admin_telemetry_disk_warning?(512.megabytes)).to be true
      expect(helper.admin_telemetry_disk_warning?(2.gigabytes)).to be false
      expect(helper.admin_telemetry_disk_warning?(nil)).to be false
    end
  end
end
