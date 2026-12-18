class ProfilesController < ApplicationController
  def show
    @user = User.where("lower(username) = ?", params[:username].to_s.downcase).first
    if @user.nil?
      redirect_to root_path, alert: "Kullanıcı bulunamadı."
      return
    end

    @stats = Watchlist::Stats.for_user(@user)
    @favorites = @user.watchlists.watched.where("user_rating >= ?", 9).reorder(user_rating: :desc, watched_at: :desc).limit(6)

    @current_tab = params[:tab].presence || "watched"

    case @current_tab
    when "plan_to_watch"
      @watchlists = @user.watchlists.plan_to_watch
    when "favorites"
      @watchlists = @user.watchlists.watched.where.not(user_rating: nil).reorder(user_rating: :desc, watched_at: :desc)
    when "community"
      @posts = @user.community_posts.includes(:community_replies).order(created_at: :desc)
    else # "watched"
      @watchlists = @user.watchlists.watched
    end

    # Apply media_type filter if provided
    if @watchlists && params[:media_type].present? && %w[movie tv].include?(params[:media_type])
      @watchlists = @watchlists.where(media_type: params[:media_type])
    end

    # Calculate taste match if current_user signed in and looking at another user
    if user_signed_in? && current_user != @user
      match = Profiles::TasteMatch.call(
        current_user.watchlists.where.not(user_rating: nil),
        @user.watchlists.where.not(user_rating: nil)
      )
      @taste_match_score = match.score
      @common_movies = match.common_movies
    end
  end
end
