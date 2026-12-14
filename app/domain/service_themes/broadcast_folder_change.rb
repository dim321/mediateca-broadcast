# frozen_string_literal: true

module ServiceThemes
  # Pushes Turbo Stream updates for a service-theme folder to the admin show page
  # (subscribed via organization media_library).
  class BroadcastFolderChange < BaseService
    def initialize(theme:, rotation:, notice:, added_item: nil, removed_item: nil)
      @theme = theme
      @rotation = rotation
      @notice = notice
      @added_item = added_item
      @removed_item = removed_item
    end

    def call
      rotation.rotation_items.reset
      broadcast_folder_list
      broadcast_place_select
      broadcast_flash
      true
    end

    private

    attr_reader :theme, :rotation, :notice, :added_item, :removed_item

    def stream_name
      [ theme.organization, :media_library ]
    end

    def broadcast_folder_list
      if removed_item
        Turbo::StreamsChannel.broadcast_remove_to(stream_name, target: dom_id(removed_item))
      elsif added_item && rotation.rotation_items.one?
        Turbo::StreamsChannel.broadcast_replace_to(
          stream_name,
          target: dom_id(rotation, :clips),
          html: render_admin(
            partial: "admin/service_themes/folder_clips",
            locals: { service_theme: theme, rotation: rotation, entering: added_item }
          )
        )
      else
        Turbo::StreamsChannel.broadcast_append_to(
          stream_name,
          target: dom_id(rotation, :clip_rows),
          html: render_admin(
            partial: "admin/service_themes/folder_clip_row",
            locals: { service_theme: theme, item: added_item, animate: true }
          )
        )
      end
    end

    def broadcast_place_select
      content_type = ServiceTheme.content_type_for_role(folder_role)
      Turbo::StreamsChannel.broadcast_replace_to(
        stream_name,
        target: dom_id(rotation, :place_select),
        html: render_admin(
          partial: "admin/service_themes/place_select",
          locals: {
            rotation: rotation,
            content_type: content_type,
            content_kinds: theme.clip_content_kinds
          }
        )
      )
    end

    def broadcast_flash
      Turbo::StreamsChannel.broadcast_replace_to(
        stream_name,
        target: "flash",
        html: render_admin(
          partial: "admin/shared/flash_message",
          locals: { type: :notice, message: notice }
        )
      )
    end

    def render_admin(partial:, locals:)
      Admin::BaseController.render(partial: partial, locals: locals)
    end

    def folder_role
      ServiceTheme::FOLDER_ROLES.find { |role| theme.rotation_for(role).id == rotation.id }
    end

    def dom_id(...)
      ActionView::RecordIdentifier.dom_id(...)
    end
  end
end
