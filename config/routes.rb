Rails.application.routes.draw do
  namespace :admin do
      resources :broadcast_point_groups
      resources :broadcast_point_group_memberships
      namespace :directory do
        resources :business_spheres
      end
      resources :locations
      resources :media_assets do
        member do
          post :mark_content_validation
          delete :revoke_content_validation
        end
      end
      resources :media_plans do
        member do
          delete :cancel
          get :reschedule
          patch :reschedule
        end
      end
      resources :advertising_orders, except: %i[destroy] do
        member do
          post :activate
          post :reject
          post :cancel
          post :copy
        end
      end
      resources :organizations
      resources :play_logs
      resource :solid_queue, only: %i[show], controller: "solid_queue"
      resources :profiles, only: %i[show]
      resources :rotations
      resources :rotation_items
      resources :service_themes do
        resources :clips, only: %i[create destroy], controller: "service_theme_clips" do
          collection do
            post :place
          end
        end
      end
      resources :screens do
        resource :playlist, only: :show, controller: "screen_playlists"
        resources :agent_commands, only: :create
      end
      resources :screen_tags
      resources :broadcast_portraits
      resources :stations do
        resource :playlist, only: :show, controller: "station_playlists"
        get "packages/:version", to: "station_packages#show", as: :package, constraints: { version: /v2|v3/ }
        resource :screen_refresh, only: :create, controller: "station_screen_refreshes"

        member do
          post :regenerate_playlists
        end
      end
      resources :tags
      resources :users

      root to: "advertising_orders#index"
    end
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html
  # Cabinet (HTML), internal JSON, and Api::V1 device routes are added in later phases (see tasks.md).

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  root "advertising_orders#index"

  resources :media_assets, only: %i[index create update show] do
    member do
      post :mark_content_validation
      delete :revoke_content_validation
    end
  end

  resources :rotations do
    resources :rotation_items, only: %i[create destroy], path: "items"
  end

  resources :broadcast_point_groups do
    member do
      post :add_screens
      delete :remove_member
    end
  end

  resources :locations, only: %i[index edit update]

  resources :owned_screens, except: %i[new create]

  resources :owned_broadcast_point_groups, except: %i[new create] do
    member do
      post :add_screens
      delete :remove_member
    end
  end

  resources :media_plans, except: %i[destroy] do
    member do
      delete :cancel
      get :reschedule
      patch :reschedule
    end
  end

  resources :advertising_orders do
    member do
      post :activate
      post :cancel
      post :copy
      get :print
      get :replace_clip
      patch :replace_clip
    end
  end

  get "finance", to: "finance#show", as: :finance

  namespace :fleet do
    resources :screens, only: %i[index show]
  end

  namespace :internal do
    patch "rotations/:rotation_id/reorder", to: "rotations/reorders#update", as: :rotation_reorder
  end

  namespace :api do
    namespace :agent do
      put "uploads/:token", to: "uploads#update", as: :upload
      namespace :v1 do
        get :package, to: "packages#show"
        get :config, to: "configs#show"
        get :commands, to: "commands#index"
        post :command_results, to: "command_results#create"
        post :play_events, to: "play_events#create"
        post :telemetry, to: "telemetries#create"
      end
      namespace :v2 do
        get :package, to: "packages#show"
      end
      namespace :v3 do
        get :package, to: "packages#show"
      end
    end
  end

  resource :account, only: %i[show update]

  get "login", to: "sessions#new", as: :login
  post "login", to: "sessions#create"
  delete "logout", to: "sessions#destroy", as: :logout

  resource :locale, only: :update
end
