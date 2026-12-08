import "@hotwired/turbo-rails"
import * as ActiveStorage from "@rails/activestorage"
import { Application } from "@hotwired/stimulus"
import { eagerLoadControllersFrom } from "@hotwired/stimulus-loading"
import ClipUploadController, { installClipUploadDirectUploadGate } from "controllers/clip_upload_controller"
import OrderGridController from "controllers/order_grid_controller"
import OrderGridDateController from "controllers/order_grid_date_controller"
import OrderMediaAssetsController from "controllers/order_media_assets_controller"
import OrderScreenPickerController from "controllers/order_screen_picker_controller"
import OrderWindowsController from "controllers/order_windows_controller"
import OrderListCopyController from "controllers/order_list_copy_controller"
import OrderMediumController from "controllers/order_medium_controller"
import MediaAssetPlayerController from "controllers/media_asset_player_controller"

installClipUploadDirectUploadGate()
ActiveStorage.start()

const application = Application.start()
application.debug = false
window.Stimulus = application

eagerLoadControllersFrom("admin/controllers", application)
application.register("clip-upload", ClipUploadController)
application.register("order-grid", OrderGridController)
application.register("order-grid-date", OrderGridDateController)
application.register("order-media-assets", OrderMediaAssetsController)
application.register("order-screen-picker", OrderScreenPickerController)
application.register("order-windows", OrderWindowsController)
application.register("order-list-copy", OrderListCopyController)
application.register("order-medium", OrderMediumController)
application.register("media-asset-player", MediaAssetPlayerController)
