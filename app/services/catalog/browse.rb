require "set"

module Catalog
  # Orchestrates catalog tab dispatch, watchlist map preloading, recommendations, and shelf dedup.
  class Browse
    Result = Data.define(
      :active_tab,
      :items,
      :hero_item,
      :user_watchlist_map,
      :recommended_items,
      :recommendation_sources,
      :based_on_high_ratings,
      :genre_sections
    )

    GenreResult = Data.define(
      :genre_id,
      :genre_name,
      :page,
      :sort_by,
      :movies,
      :total_pages,
      :total_results,
      :user_watchlist_map
    )

    FEATURED_MOVIE_GENRES = [
      { id: 878, name: "Bilimkurgu" },
      { id: 28, name: "Aksiyon" },
      { id: 18, name: "Dram" },
      { id: 35, name: "Komedi" }
    ].freeze

    FEATURED_TV_GENRES = [
      { id: 10765, name: "Bilimkurgu & Fantazi" },
      { id: 18, name: "Dram" },
      { id: 80, name: "Suç" },
      { id: 9648, name: "Gizem" },
      { id: 35, name: "Komedi" }
    ].freeze

    ALLOWED_GENRE_SORTS = %w[popularity.desc vote_average.desc primary_release_date.desc].freeze

    def initialize(service: TmdbService.new, recommendations: nil)
      @service = service
      @recommendations = recommendations || Recommendations::Engine.new(client: service)
    end

    def movies(tab:, page:, user: nil, watchlist_map: nil, catalog_frame: false)
      active_tab = tab.presence || "popular"
      response = case active_tab
                 when "trending"  then @service.trending(page: page)
                 when "top_rated" then @service.top_rated_movies(page: page)
                 when "tv"        then @service.popular_tv(page: page)
                 else @service.popular_movies(page: page)
                 end

      items = response["results"] || []
      map = resolve_watchlist_map(user, watchlist_map)

      if catalog_frame || active_tab != "popular"
        return Result.new(
          active_tab: active_tab,
          items: items,
          hero_item: (catalog_frame ? nil : items.first),
          user_watchlist_map: map,
          recommended_items: [],
          recommendation_sources: [],
          based_on_high_ratings: false,
          genre_sections: []
        )
      end

      rec_data = if user.present? || watchlist_map.present?
        top_grid_ids = items.map { |m| m["id"].to_i }.to_set
        @recommendations.mixed(
          watched_items: watched_from(map),
          blocked_pairs: map.keys.to_set,
          limit: 15,
          max_sources: 6,
          exclude_ids: top_grid_ids
        )
      else
        empty_recommendations
      end

      recommended_items = rec_data[:items]
      already_shown_ids = (items + recommended_items).map { |m| m["id"].to_i }.to_set
      genre_sections = @service.build_unique_genre_sections(
        FEATURED_MOVIE_GENRES,
        per_section: 15,
        exclude_ids: already_shown_ids
      )

      Result.new(
        active_tab: active_tab,
        items: items,
        hero_item: items.first,
        user_watchlist_map: map,
        recommended_items: recommended_items,
        recommendation_sources: rec_data[:sources],
        based_on_high_ratings: rec_data[:based_on_high_ratings],
        genre_sections: genre_sections
      )
    end

    def tv_shows(tab:, page:, user: nil, watchlist_map: nil, catalog_frame: false)
      raw_tab = tab.presence || "popular"
      case raw_tab
      when "trending"
        active_tab = "trending"
        response = @service.trending_tv(page: page)
      when "top_rated"
        active_tab = "top_rated"
        response = @service.top_rated_tv(page: page)
      else
        active_tab = "popular"
        response = @service.popular_tv(page: page)
      end

      items = (response["results"] || []).each { |item| item["media_type"] ||= "tv" }
      map = resolve_watchlist_map(user, watchlist_map)

      if catalog_frame
        return Result.new(
          active_tab: active_tab,
          items: items,
          hero_item: nil,
          user_watchlist_map: map,
          recommended_items: [],
          recommendation_sources: [],
          based_on_high_ratings: false,
          genre_sections: []
        )
      end

      rec_data = if user.present? || watchlist_map.present?
        top_tv_ids = items.map { |t| t["id"].to_i }.to_set
        @recommendations.mixed(
          watched_items: watched_from(map),
          blocked_pairs: map.keys.to_set,
          media_type: "tv",
          limit: 15,
          max_sources: 6,
          exclude_ids: top_tv_ids
        )
      else
        empty_recommendations
      end

      recommended_items = rec_data[:items]
      already_shown_tv_ids = (items + recommended_items).map { |t| t["id"].to_i }.to_set
      genre_sections = @service.build_unique_tv_genre_sections(
        FEATURED_TV_GENRES,
        per_section: 15,
        exclude_ids: already_shown_tv_ids
      )

      Result.new(
        active_tab: active_tab,
        items: items,
        hero_item: items.first,
        user_watchlist_map: map,
        recommended_items: recommended_items,
        recommendation_sources: rec_data[:sources],
        based_on_high_ratings: rec_data[:based_on_high_ratings],
        genre_sections: genre_sections
      )
    end

    def genre(genre_id:, page:, sort_by:, user: nil, watchlist_map: nil)
      normalized_sort = ALLOWED_GENRE_SORTS.include?(sort_by) ? sort_by : "popularity.desc"
      all_genres = @service.genres["genres"] || []
      genre_obj = all_genres.find { |g| g["id"].to_s == genre_id.to_s }
      genre_name = genre_obj ? genre_obj["name"] : "Kategori ##{genre_id}"

      response = @service.discover_by_genre(genre_id, page: page, sort_by: normalized_sort)

      GenreResult.new(
        genre_id: genre_id,
        genre_name: genre_name,
        page: page,
        sort_by: normalized_sort,
        movies: response["results"] || [],
        total_pages: [response["total_pages"].to_i, 500].min,
        total_results: response["total_results"].to_i,
        user_watchlist_map: resolve_watchlist_map(user, watchlist_map)
      )
    end

    private

    def resolve_watchlist_map(user, watchlist_map)
      return watchlist_map if watchlist_map
      return user.watchlist_map if user

      {}
    end

    def watched_from(map)
      map.values.select(&:watched?).sort_by do |w|
        [w.watched_at ? w.watched_at.to_f : 0.0, w.updated_at ? w.updated_at.to_f : 0.0]
      end.reverse
    end

    def empty_recommendations
      { items: [], sources: [], based_on_high_ratings: false }
    end
  end
end
