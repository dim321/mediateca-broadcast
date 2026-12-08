// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import * as ActiveStorage from "@rails/activestorage"
import { installClipUploadDirectUploadGate } from "controllers/clip_upload_controller"
import "controllers"

installClipUploadDirectUploadGate()
ActiveStorage.start()
