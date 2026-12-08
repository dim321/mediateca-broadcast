# Pin npm packages by running ./bin/importmap

pin "application", preload: "application"
pin "admin", to: "admin.js", preload: "admin"
pin "@rails/activestorage", to: "activestorage.esm.js"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin "sortablejs", to: "https://cdn.jsdelivr.net/npm/sortablejs@1.15.6/+esm"
pin "mpegts.js", to: "https://cdn.jsdelivr.net/npm/mpegts.js@1.8.0/+esm"
pin_all_from "app/javascript/controllers", under: "controllers", preload: "application"
pin_all_from "app/javascript/admin/controllers", under: "admin/controllers", preload: "admin"
