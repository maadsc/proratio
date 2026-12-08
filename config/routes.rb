require "sidekiq/web"

Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check
  get "health" => "health#show"
  get "metrics" => "metrics#show"

  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      resources :customers, only: %i[create show] do
        get :entitlements, on: :member
      end
      resources :subscriptions, only: %i[create show update] do
        member do
          post :preview
          post :cancel
        end
      end
      resources :usage_events, only: :create
      resources :invoices, only: %i[index show]
    end
  end

  namespace :webhooks do
    post "psp" => "psp#create"
  end

  namespace :admin do
    root "dashboard#show"
    resources :customers, only: %i[index show]
    resources :invoices, only: :show do
      post :void, on: :member
    end
    resources :payments, only: %i[index show] do
      member do
        post :allocate
        post :suggest
      end
    end
    resources :match_suggestions, only: [] do
      member do
        post :accept
        post :reject
      end
    end
    get "revenue" => "revenue#show"
  end

  mount Sidekiq::Web => "/sidekiq"
  root to: redirect("/admin")
end
