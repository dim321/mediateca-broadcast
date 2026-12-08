# frozen_string_literal: true

Rails.application.config.to_prepare do
  controller = ActiveStorage::DirectUploadsController
  next if controller.ancestors.include?(MediaAssetDirectUpload)

  controller.prepend(MediaAssetDirectUpload)
end
