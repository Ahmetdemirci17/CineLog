class BotVerificationsController < ApplicationController
  skip_before_action :verify_authenticity_token, only: :create

  def create
    token = params[:token].to_s
    verified = Rails.application.message_verifier(:bot_challenge).verified(token, purpose: :bot_challenge)

    if verified == "ok"
      cookies.signed[:cl_human] = {
        value: "1",
        expires: 24.hours.from_now,
        httponly: true,
        same_site: :lax,
        secure: Rails.env.production?
      }
      head :no_content
    else
      head :forbidden
    end
  end
end
