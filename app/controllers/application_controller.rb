# frozen_string_literal: true

class ApplicationController < ActionController::Base
  respond_to :json, :html
  protect_from_forgery unless: -> { request.format.json? }
  include PackageIframeBehavior

  # protect_from_forgery with: :null_session

  layout :layout_by_resource

  # Campaign HTML for the premailer: fetched by Campaign#apply_premailer with a
  # short-lived signed token, or viewed by an agent of the app.
  def preview
    @app = preview_app
    return head :not_found unless @app

    @campaign = @app.campaigns.find(params.expect(:id))
    render "campaigns/iframe", layout: false
  end

  def dummy_webhook
    render status: :ok, json: { ok: true }
  end

  def current_user
    return auth0_resource if auth0_enabled?

    current_resource_owner || warden.authenticate(:agent)
  rescue StandardError
    nil
  end

  def authorize_by_encrypted_params
    @app.decrypt(request.headers["HTTP_ENC_DATA"])
  end

  def cookie_namespace
    :"chaskiq_session_id_#{@app.key.gsub('-', '')}"
  end

  def render_empty
    render html: "", layout: "application"
  end

  def user_session
    render json: { current_user: {
      email: current_user.email
    } }
  end

  def catch_all
    render_empty
  end

  # Devise code
  before_action :configure_permitted_parameters, if: :devise_controller?

  def enabled_subscriptions?
    stripe_subscriptions? || paddle_subscriptions?
  end

  def stripe_subscriptions?
    Chaskiq::Config.get("STRIPE_PRIVATE_KEY").present?
  end

  def paddle_subscriptions?
    Chaskiq::Config.get("PADDLE_PUBLIC_KEY").present? &&
      Chaskiq::Config.get("PADDLE_VENDOR_ID").present? &&
      Chaskiq::Config.get("PADDLE_SECRET_TOKEN").present?
  end

  def auth0_enabled?
    Chaskiq::Config.get("AUTH0_ENABLED") == "true"
  end

  helper_method :enabled_subscriptions?
  helper_method :paddle_subscriptions?
  helper_method :stripe_subscriptions?
  helper_method :auth0_enabled?

  protected

  # Devise methods
  # Authentication key(:username) and password field will be added automatically by devise.
  def configure_permitted_parameters
    added_attrs = %i[email first_name last_name]
    devise_parameter_sanitizer.permit :sign_up, keys: added_attrs
    devise_parameter_sanitizer.permit :account_update, keys: added_attrs
  end

  def set_locale
    http_locale = request.headers["HTTP_LANG"]
    http_splitted_locale = http_locale ? http_locale.to_s.split("-").first.to_sym : nil

    locale = if lang_available?(http_splitted_locale)
               http_splitted_locale
             else
               I18n.default_locale
             end

    I18n.locale = begin
      locale
    rescue StandardError
      I18n.default_locale
    end
  end

  private

  def lang_available?(lang)
    return false if lang.blank?

    I18n.available_locales.include?(lang.to_sym)
  end

  def preview_app
    token = request.headers[Campaign::PREMAILER_TOKEN_HEADER]
    if Campaign.premailer_token_valid?(token, app_key: params[:app], campaign_id: params[:id])
      App.find_by(key: params[:app])
    else
      agent = preview_agent
      app = agent&.apps&.find_by(key: params[:app])
      app if app && AppPolicy.new(app, user: agent).apply(:can_read_campaigns?)
    end
  end

  # The campaign editor shows the preview in an iframe, authenticated by the
  # agent's cookie session (also in Auth0 mode). Unlike current_user a bearer
  # token does not sign its owner into the browser session here.
  def preview_agent
    token = doorkeeper_token
    return Agent.find_by(id: token.resource_owner_id) if token&.accessible?

    warden.authenticate(:agent)
  rescue StandardError
    nil
  end

  def auth0_resource
    if (token = request.headers["Authorization"].split&.last) && token.present?
      @agent ||= AuthIdentity.find_agent_from_token(token)
      if @agent
        sign_in(@agent, scope: "agent")
        @agent
      end
    end
  end

  def current_resource_owner
    # revoked tokens (logout, refresh) are refused like expired ones, as on the websocket
    return unless doorkeeper_token&.accessible?

    agent = Agent.find(doorkeeper_token.resource_owner_id)
    sign_in(agent, scope: "agent")
    agent
  end

  def layout_by_resource
    if devise_controller?
      "devise"
    else
      "application"
    end
  end
end
