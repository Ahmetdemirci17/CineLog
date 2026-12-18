module Admin
  class BaseController < ApplicationController
    before_action :require_admin!
    before_action :set_no_cache_headers

    private

    def require_admin!
      unless user_signed_in? && current_user.admin?
        render file: Rails.public_path.join("404.html"), status: :not_found, layout: false
      end
    end

    def set_no_cache_headers
      response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate, max-age=0"
      response.headers["X-Robots-Tag"] = "noindex, nofollow"
    end
  end
end
