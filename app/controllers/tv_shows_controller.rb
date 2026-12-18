class TvShowsController < ApplicationController
  before_action :mark_verified_browser, only: :index

  def index
    result = Catalog::Browse.new.tv_shows(
      tab: params[:tab],
      page: sanitized_page,
      user: current_user,
      catalog_frame: turbo_frame_request_id == "tv_shows_catalog"
    )

    @active_tab = result.active_tab
    @items = result.items
    @hero_item = result.hero_item
    @user_watchlist_map = result.user_watchlist_map
    @recommended_items = result.recommended_items
    @recommendation_sources = result.recommendation_sources
    @based_on_high_ratings = result.based_on_high_ratings
    @genre_sections = result.genre_sections
  end

  def show
    return if require_browser_for_uncached_detail("tv", params[:id])

    @tv = TmdbService.new.tv_details(params[:id])
    if @tv.blank? || @tv["id"].blank?
      redirect_to root_path, alert: "Dizi bulunamadı."
      return
    end

    @media_type = "tv"
    if user_signed_in?
      @watchlist_item = current_user.watchlists.find_by(tmdb_id: @tv["id"], media_type: "tv")
    end
    @community_posts = CommunityPost.where(tmdb_id: @tv["id"], media_type: "tv").recent.limit(5)
  end
end
