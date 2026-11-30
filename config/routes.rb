Rails.application.routes.draw do
  # Health check
  get "up" => "rails/health#show", as: :rails_health_check

  # Root
  root "dashboard#index"

  # Authentication
  get    "login",  to: "sessions#new",     as: :login
  post   "login",  to: "sessions#create"
  delete "logout", to: "sessions#destroy", as: :logout

  # User registration & settings
  get  "signup", to: "users#new",    as: :signup
  post "signup", to: "users#create"
  resources :users, only: [ :edit, :update ]
  post "settings/verify", to: "users#verify", as: :verify_settings

  # Dashboard
  get "dashboard", to: "dashboard#index", as: :dashboard

  # Expenses
  resources :expenses, only: [ :index, :show, :new, :create, :destroy ] do
    collection do
      get  :import_csv
      post :import_csv, action: :process_csv
    end
  end

  # Syncs
  resources :syncs, only: [ :index, :show ] do
    collection do
      post :from_expensify
      post :upload_pending
    end
  end
end
