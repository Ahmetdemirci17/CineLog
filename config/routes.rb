Rails.application.routes.draw do
  devise_for :users, controllers: { omniauth_callbacks: 'users/omniauth_callbacks' }
  get "mobile_auth/start", to: "mobile_auth#start", as: :mobile_auth_start
  get "mobile_auth/redeem", to: "mobile_auth#redeem", as: :mobile_auth_redeem

  root "movies#index"

  resources :movies, only: [:index, :show]
  resources :tv_shows, only: [:index, :show], path: "tv"
  get "search", to: "movies#search", as: :search
  get "search/suggestions", to: "movies#suggestions", as: :search_suggestions
  resources :genres, only: [:index, :show], path: "katalog"
  resources :people, only: [:show], path: "oyuncu"

  resources :watchlists, only: [:index, :create, :update, :destroy]

  resources :community_posts, path: "community" do
    resources :community_replies, only: [:create, :destroy], path: "replies"
  end

  get "u/:username", to: "profiles#show", as: :user_profile
  get "profil/:username", to: "profiles#show", as: :profile

  admin_path = ENV.fetch("ADMIN_PATH", "yonetim-merkezi").delete_prefix("/")
  namespace :admin, path: admin_path do
    root to: "dashboard#index"
    resources :users, only: [:index, :show, :destroy] do
      member do
        patch :toggle_admin
      end
    end
    resources :community_posts, only: [:index, :show, :destroy] do
      resources :community_replies, only: [:destroy]
    end
    resources :watchlists, only: [:index, :destroy]
  end

  # Hotwire Native Path Configuration
  resources :configurations, only: [] do
    collection do
      get :ios_v1, defaults: { format: :json }
      get :android_v1, defaults: { format: :json }
    end
  end

  # Render dynamic PWA files from app/views/pwa/*
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker
  post "verify-browser", to: "bot_verifications#create", as: :verify_browser
  post "locale", to: "locales#update", as: :locale

  get "up" => "rails/health#show", as: :rails_health_check
end
