class Users::OmniauthCallbacksController < Devise::OmniauthCallbacksController
  skip_before_action :verify_authenticity_token, only: :failure

  def google_oauth2
    mobile_oauth = session.delete(:mobile_oauth)
    auth = request.env["omniauth.auth"]
    if auth.blank?
      return render_mobile_oauth_bridge(error: "missing") if mobile_oauth

      redirect_to new_user_session_path, alert: "Google kimlik doğrulama bilgisi alınamadı."
      return
    end

    @user = User.from_omniauth(auth)

    if @user&.persisted?
      if mobile_oauth
        render_mobile_oauth_bridge(token: MobileAuthController.generate_token_for(@user))
      else
        @user.remember_me = true
        flash[:notice] = I18n.t "devise.omniauth_callbacks.success", kind: "Google", default: "Google ile başarıyla giriş yapıldı."
        sign_in_and_redirect @user, event: :authentication
      end
    else
      session["devise.google_data"] = auth.respond_to?(:except) ? auth.except("extra") : nil
      alert_msg = @user&.errors&.full_messages&.join("\n").presence || "Google ile hesap oluşturulamadı."
      return render_mobile_oauth_bridge(error: alert_msg) if mobile_oauth

      redirect_to new_user_registration_url, alert: alert_msg
    end
  end

  def failure
    if session.delete(:mobile_oauth)
      render_mobile_oauth_bridge(error: "cancelled")
    elsif user_signed_in?
      redirect_to root_path, notice: "Oturumunuz zaten açık."
    else
      redirect_to root_path, alert: "Google ile giriş yapılırken bir hata oluştu veya işlem iptal edildi."
    end
  end

  private

  def render_mobile_oauth_bridge(token: nil, error: nil)
    @deep_link_error = error
    @deep_link_url = MobileAuthController.deep_link_url(token:, error:)
    render "mobile_auth/bridge", layout: false
  end
end
