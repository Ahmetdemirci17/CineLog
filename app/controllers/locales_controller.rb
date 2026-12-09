class LocalesController < ApplicationController
  def update
    requested = params[:locale].to_s.downcase.to_sym
    locale = I18n.available_locales.include?(requested) ? requested : I18n.default_locale

    cookies[:cl_locale] = {
      value: locale.to_s,
      expires: 1.year.from_now,
      same_site: :lax,
      secure: Rails.env.production?
    }

    redirect_back fallback_location: root_path
  end
end
