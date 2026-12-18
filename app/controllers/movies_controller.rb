class MoviesController < ApplicationController
  before_action :mark_verified_browser, only: :index

  def index
    result = Catalog::Browse.new.movies(
      tab: params[:tab],
      page: sanitized_page,
      user: current_user,
      catalog_frame: turbo_frame_request_id == "movies_catalog"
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
    return if require_browser_for_uncached_detail("movie", params[:id])

    @movie = TmdbService.new.movie_details(params[:id])
    if @movie.blank? || @movie["id"].blank?
      redirect_to root_path, alert: "Film bulunamadı."
      return
    end

    @media_type = "movie"
    @watchlist_map = {}
    if user_signed_in?
      @watchlist_item = current_user.watchlists.find_by(tmdb_id: @movie["id"], media_type: "movie")
      rec_ids = Array(@movie.dig("recommendations", "results")).first(5).filter_map { |r| r["id"] }
      @watchlist_map = current_user.watchlist_map(tmdb_ids: rec_ids, media_type: "movie") if rec_ids.any?
    end
    @community_posts = CommunityPost.where(tmdb_id: @movie["id"], media_type: "movie").recent.limit(5)
  end

  def search
    @query = params[:query].to_s.strip
    if @query.present?
      response = TmdbService.new.search_multi(query: @query, page: sanitized_page)
      all_results = response["results"] || []

      # Separate people and movies/series
      @people_results = all_results.select { |item| item["media_type"] == "person" }
      @media_results = all_results.select do |item|
        %w[movie tv].include?(item["media_type"]) || (item["media_type"] != "person" && (item["title"].present? || item["name"].present?))
      end
      @results = @media_results
    else
      @people_results = []
      @media_results = []
      @results = []
    end

    @user_watchlist_map = current_user&.watchlist_map || {}
  end

  def suggestions
    @query = params[:query].to_s.strip
    if @query.length >= 2
      response = TmdbService.new.search_multi(query: @query, page: 1)
      @results = (response["results"] || []).select do |item|
        %w[movie tv person].include?(item["media_type"]) || (item["title"].present? || item["name"].present?)
      end.first(6)
    else
      @results = []
    end

    render layout: false
  end
end
