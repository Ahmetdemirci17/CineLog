class GenresController < ApplicationController
  before_action :mark_verified_browser, only: [:index, :show]

  def index
    @genres = TmdbService.new.genres["genres"] || []
    @user_watchlist_map = current_user&.watchlist_map || {}
  end

  def show
    result = Catalog::Browse.new.genre(
      genre_id: params[:id],
      page: sanitized_page,
      sort_by: params[:sort_by],
      user: current_user
    )

    @genre_id = result.genre_id
    @page = result.page
    @sort_by = result.sort_by
    @genre_name = result.genre_name
    @movies = result.movies
    @total_pages = result.total_pages
    @total_results = result.total_results
    @user_watchlist_map = result.user_watchlist_map
  end
end
