require "test_helper"

class Catalog::BrowseTest < ActiveSupport::TestCase
  Entry = Data.define(:id, :tmdb_id, :media_type, :title, :user_rating, :watched_at, :updated_at, :watched?)

  class FakeService
    attr_reader :calls

    def initialize
      @calls = []
    end

    def popular_movies(page:)
      @calls << [:popular_movies, page]
      { "results" => [{ "id" => 1, "title" => "Popular Movie" }] }
    end

    def trending(page:)
      @calls << [:trending, page]
      { "results" => [{ "id" => 2, "title" => "Trending Item" }] }
    end

    def top_rated_movies(page:)
      @calls << [:top_rated_movies, page]
      { "results" => [{ "id" => 3, "title" => "Top Movie" }] }
    end

    def popular_tv(page:)
      @calls << [:popular_tv, page]
      { "results" => [{ "id" => 10, "name" => "Popular Show" }] }
    end

    def trending_tv(page:)
      @calls << [:trending_tv, page]
      { "results" => [{ "id" => 11, "name" => "Trending Show" }] }
    end

    def top_rated_tv(page:)
      @calls << [:top_rated_tv, page]
      { "results" => [{ "id" => 12, "name" => "Top Show" }] }
    end

    def build_unique_genre_sections(genres, per_section:, exclude_ids:)
      @calls << [:build_unique_genre_sections, genres.size, per_section, exclude_ids]
      [{ id: 878, name: "Bilimkurgu", items: [] }]
    end

    def build_unique_tv_genre_sections(genres, per_section:, exclude_ids:)
      @calls << [:build_unique_tv_genre_sections, genres.size, per_section, exclude_ids]
      [{ id: 10765, name: "Bilimkurgu & Fantazi", items: [] }]
    end

    def genres
      @calls << [:genres]
      { "genres" => [{ "id" => 28, "name" => "Aksiyon" }] }
    end

    def discover_by_genre(genre_id, page:, sort_by:)
      @calls << [:discover_by_genre, genre_id, page, sort_by]
      { "results" => [{ "id" => 50, "title" => "Action" }], "total_pages" => 999, "total_results" => 1000 }
    end
  end

  class FakeRecommendations
    attr_reader :calls

    def initialize(items: [])
      @items = items
      @calls = []
    end

    def mixed(**kwargs)
      @calls << kwargs
      { items: @items, sources: [], based_on_high_ratings: @items.any? }
    end
  end

  test "movies dispatches popular tab, runs recommendations for preloaded watchlist_map, and excludes shown IDs from genre shelves" do
    service = FakeService.new
    recs = FakeRecommendations.new(items: [{ "id" => 99, "title" => "Rec Movie" }])
    watched_entry = Entry.new(
      id: 1, tmdb_id: 77, media_type: "movie", title: "Watched",
      user_rating: 9, watched_at: Time.current, updated_at: Time.current, watched?: true
    )
    map = { [77, "movie"] => watched_entry }

    result = Catalog::Browse.new(service: service, recommendations: recs).movies(
      tab: nil,
      page: 1,
      watchlist_map: map,
      catalog_frame: false
    )

    assert_equal "popular", result.active_tab
    assert_equal({ "id" => 1, "title" => "Popular Movie" }, result.hero_item)
    assert_equal [{ "id" => 99, "title" => "Rec Movie" }], result.recommended_items
    assert_equal 1, recs.calls.size
    assert_equal Set.new([1]), recs.calls.first[:exclude_ids]

    shelf_call = service.calls.find { |c| c.first == :build_unique_genre_sections }
    assert_equal Set.new([1, 99]), shelf_call.last
  end

  test "movies skips recommendations, hero_item, and genre shelves on catalog_frame requests" do
    service = FakeService.new
    recs = FakeRecommendations.new

    result = Catalog::Browse.new(service: service, recommendations: recs).movies(
      tab: "trending",
      page: 2,
      watchlist_map: { [1, "movie"] => Entry.new(id: 1, tmdb_id: 1, media_type: "movie", title: "A", user_rating: 9, watched_at: nil, updated_at: nil, watched?: true) },
      catalog_frame: true
    )

    assert_equal "trending", result.active_tab
    assert_nil result.hero_item
    assert_empty result.recommended_items
    assert_empty result.genre_sections
    assert_empty recs.calls
    assert_equal [[:trending, 2]], service.calls
  end

  test "tv_shows tags media_type as tv and skips shelves on catalog_frame" do
    service = FakeService.new
    recs = FakeRecommendations.new(items: [{ "id" => 88, "name" => "Rec TV" }])

    full = Catalog::Browse.new(service: service, recommendations: recs).tv_shows(
      tab: "unknown",
      page: 1,
      watchlist_map: {},
      catalog_frame: false
    )
    assert_equal "popular", full.active_tab
    assert_equal "tv", full.items.first["media_type"]
    assert_equal({ "id" => 10, "name" => "Popular Show", "media_type" => "tv" }, full.hero_item)
    assert_empty recs.calls, "Empty watchlist_map should not compute recommendations"
    assert_equal 1, service.calls.count { |c| c.first == :build_unique_tv_genre_sections }

    frame = Catalog::Browse.new(service: service, recommendations: recs).tv_shows(
      tab: "top_rated",
      page: 1,
      catalog_frame: true
    )
    assert_equal "top_rated", frame.active_tab
    assert_nil frame.hero_item
    assert_empty frame.genre_sections
  end

  test "genre sanitizes sort_by, resolves genre_name, and clamps total_pages to 500" do
    service = FakeService.new

    result = Catalog::Browse.new(service: service).genre(
      genre_id: 28,
      page: 2,
      sort_by: "injected.desc"
    )

    assert_equal "Aksiyon", result.genre_name
    assert_equal "popularity.desc", result.sort_by
    assert_equal 500, result.total_pages
    assert_equal 1000, result.total_results
    assert_includes service.calls, [:discover_by_genre, 28, 2, "popularity.desc"]
  end
end
