require "test_helper"

class Watchlist::MetadataSyncTest < ActiveSupport::TestCase
  class FakeDetailsClient
    attr_reader :calls

    def initialize(movies: {}, tvs: {})
      @movies = movies
      @tvs = tvs
      @calls = []
    end

    def movie_details(id)
      @calls << [:movie, id]
      @movies[id]
    end

    def tv_details(id)
      @calls << [:tv, id]
      @tvs[id]
    end
  end

  setup do
    @user = User.create!(
      email: "sync_#{SecureRandom.hex(4)}@example.com",
      username: "sync_#{SecureRandom.hex(4)}",
      password: "password123"
    )
  end

  test "Watchlist#save never triggers network metadata sync on its own" do
    watchlist = @user.watchlists.create!(tmdb_id: 550, media_type: "movie", title: "Fight Club")
    assert_nil watchlist.runtime
    assert_nil watchlist.genres
  end

  test "populates movie and tv metadata with defaults, caches valid payloads, and respects persist flag" do
    cache = ActiveSupport::Cache::MemoryStore.new
    client = FakeDetailsClient.new(
      movies: { 550 => { "id" => 550, "genres" => [{ "name" => "Dram" }] } },
      tvs: { 1396 => { "id" => 1396, "episode_run_time" => [], "genres" => [{ "name" => "Suç" }, { "name" => "Dram" }] } }
    )

    movie_item = @user.watchlists.create!(tmdb_id: 550, media_type: "movie", title: "Fight Club")
    Watchlist::MetadataSync.call(movie_item, client: client, cache: cache, persist: false)
    assert_equal 100, movie_item.runtime
    assert_equal "Dram", movie_item.genres
    assert_nil movie_item.reload.runtime, "persist: false should not save to DB"

    tv_item = @user.watchlists.create!(tmdb_id: 1396, media_type: "tv", title: "Breaking Bad")
    Watchlist::MetadataSync.call(tv_item, client: client, cache: cache, persist: true)
    assert_equal 45, tv_item.reload.runtime
    assert_equal "Suç, Dram", tv_item.genres

    # Subsequent sync for another item with same tmdb_id uses cache without calling client
    second_movie = Watchlist.new(tmdb_id: 550, media_type: "movie", title: "Fight Club")
    Watchlist::MetadataSync.call(second_movie, client: client, cache: cache, persist: false)
    assert_equal 100, second_movie.runtime
    assert_equal [[:movie, 550], [:tv, 1396]], client.calls
  end

  test "skips items that already have runtime and genres" do
    cache = ActiveSupport::Cache::MemoryStore.new
    client = FakeDetailsClient.new
    item = Watchlist.new(tmdb_id: 1, media_type: "movie", title: "Done", runtime: 120, genres: "Dram")

    Watchlist::MetadataSync.call(item, client: client, cache: cache, persist: false)
    assert_empty client.calls
  end

  test "does not cache failed responses and rescues client errors" do
    cache = ActiveSupport::Cache::MemoryStore.new
    failing_client = Object.new
    failing_client.define_singleton_method(:movie_details) { |_id| raise Faraday::TimeoutError, "timeout" }

    item = Watchlist.new(tmdb_id: 999, media_type: "movie", title: "Timeout Film")
    Watchlist::MetadataSync.call(item, client: failing_client, cache: cache, persist: false)

    assert_nil item.runtime
    assert_not cache.exist?("stats_details/movie/999")
  end
end
