class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern, unless: :hotwire_native_app?

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  helper_method :hotwire_native_app?, :turbo_native_app?

  around_action :switch_locale
  before_action :configure_permitted_parameters, if: :devise_controller?
  before_action :prevent_caching_on_auth_pages, if: :devise_controller?

  rescue_from ActionController::InvalidAuthenticityToken, with: :handle_invalid_authenticity_token

  protected

  def hotwire_native_app?
    request.user_agent.to_s.match?(/(Turbo|Hotwire) Native/i)
  end
  alias_method :turbo_native_app?, :hotwire_native_app?

  def after_sign_in_path_for(resource)
    return turbo_recede_historical_location_url if hotwire_native_app?

    super
  end

  def after_sign_out_path_for(resource_or_scope)
    return turbo_refresh_historical_location_url if hotwire_native_app?

    super
  end

  def configure_permitted_parameters
    devise_parameter_sanitizer.permit(:sign_up, keys: [:username])
    devise_parameter_sanitizer.permit(:account_update, keys: [:username])
  end

  private

  def switch_locale(&action)
    raw = params[:locale].presence || cookies[:cl_locale].presence
    candidate = raw.to_s.downcase.to_sym
    locale = I18n.available_locales.include?(candidate) ? candidate : I18n.default_locale
    I18n.with_locale(locale, &action)
  end

  def sanitized_page(max: 500)
    params[:page].to_i.clamp(1, max)
  end

  def bot_challenge_enabled?
    return true if ENV["ENABLE_BOT_CHALLENGE"] == "true"

    Rails.env.production? && ENV["DISABLE_BOT_CHALLENGE"] != "true"
  end

  def mark_verified_browser
    return if cookies.signed[:cl_human].present?

    cookies.signed[:cl_human] = {
      value: "1",
      expires: 24.hours.from_now,
      httponly: true,
      same_site: :lax,
      secure: Rails.env.production?
    }
  end

  def require_browser_for_uncached_detail(media_type, id)
    return false unless bot_challenge_enabled?
    return false if user_signed_in? || hotwire_native_app?
    return false if cookies.signed[:cl_human].present?
    return false if request.headers["Turbo-Frame"].present?
    return false if TmdbService.detail_cached?(media_type, id)

    response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate, max-age=0"
    @bot_challenge_token = Rails.application.message_verifier(:bot_challenge).generate(
      "ok",
      expires_in: 2.minutes,
      purpose: :bot_challenge
    )
    render "shared/bot_challenge", layout: false, status: :ok
    true
  end

  def prevent_caching_on_auth_pages
    response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate, max-age=0"
    response.headers["Pragma"] = "no-cache"
    response.headers["Expires"] = "0"
  end

  def handle_invalid_authenticity_token
    if user_signed_in?
      redirect_to root_path, notice: "Oturumunuz zaten açık."
    else
      redirect_to new_user_session_path, alert: "Sayfa süresi doldu, lütfen tekrar giriş yapın."
    end
  end
end
