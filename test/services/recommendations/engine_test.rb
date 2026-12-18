require "test_helper"

class Recommendations::EngineTest < ActiveSupport::TestCase
  Source = Data.define(:id, :tmdb_id, :media_type, :title, :user_rating, :watched_at, :updated_at, :watched?)

  class FakeClient
    attr_reader :calls

    def initialize(mapping = {})
      @mapping = mapping
      @calls = []
    end

    def movie_recommendations(id, **)
      @calls << [:movie, id]
      { "results" => (@mapping[[:movie, id]] || []).map(&:dup) }
    end

    def tv_recommendations(id, **)
      @calls << [:tv, id]
      { "results" => (@mapping[[:tv, id]] || []).map(&:dup) }
    end
  end

  def make_source(id:, tmdb_id:, media_type: "movie", title: "Title #{tmdb_id}", user_rating: 9)
    Source.new(
      id: id,
      tmdb_id: tmdb_id,
      media_type: media_type,
      title: title,
      user_rating: user_rating,
      watched_at: Time.current,
      updated_at: Time.current,
      watched?: true
    )
  end

  test "parse_source_param handles prefixed and separate media types safely" do
    assert_equal ["100", "tv"], Recommendations::Engine.parse_source_param("tv:100", "movie")
    assert_equal ["100", nil], Recommendations::Engine.parse_source_param("bad:100")
    assert_equal ["100", "movie"], Recommendations::Engine.parse_source_param("100", "movie")
    assert_equal ["100", nil], Recommendations::Engine.parse_source_param("100", "other")
  end

  test "mixed interleaves high-rated sources, filters low ratings and blocked pairs, and ignores disliked items" do
    s1 = make_source(id: 1, tmdb_id: 10, title: "Prestij", user_rating: 10)
    s2 = make_source(id: 2, tmdb_id: 20, title: "Başlangıç", user_rating: 9)
    low = make_source(id: 3, tmdb_id: 30, title: "Kötü Film", user_rating: 3)

    client = FakeClient.new({
      [:movie, 10] => [
        { "id" => 101, "title" => "A1", "vote_average" => 7.8, "vote_count" => 1000 },
        { "id" => 102, "title" => "Low VoteAvg", "vote_average" => 5.1, "vote_count" => 200 },
        { "id" => 999, "title" => "Blocked Movie", "vote_average" => 8.0, "vote_count" => 1000 },
        { "id" => 888, "title" => "Excluded Grid", "vote_average" => 8.0, "vote_count" => 1000 }
      ],
      [:movie, 20] => [
        { "id" => 201, "title" => "B1", "vote_average" => 8.1, "vote_count" => 2000 },
        { "id" => 101, "title" => "Duplicate A1", "vote_average" => 7.8, "vote_count" => 1000 }
      ],
      [:movie, 30] => [
        { "id" => 301, "title" => "Should Not Fetch", "vote_average" => 8.0, "vote_count" => 500 }
      ]
    })

    engine = Recommendations::Engine.new(client: client, rng: Random.new(1))
    result = engine.mixed(
      watched_items: [s1, s2, low],
      blocked_pairs: Set.new([[999, "movie"], [201, "tv"]]),
      exclude_ids: Set.new([888]),
      limit: 10
    )

    ids = result[:items].map { |i| i["id"] }
    refute_includes client.calls, [:movie, 30]
    refute_includes ids, 102
    refute_includes ids, 999
    refute_includes ids, 888
    assert_equal [101, 201], ids.sort
    assert_equal 2, ids.size
    assert_equal true, result[:based_on_high_ratings]
  end

  test "mixed falls back to unrated items with based_on_high_ratings false" do
    unrated = make_source(id: 1, tmdb_id: 50, title: "Unrated", user_rating: nil)
    client = FakeClient.new({
      [:movie, 50] => [{ "id" => 501, "title" => "Rec", "vote_average" => 7.5, "vote_count" => 100 }]
    })

    result = Recommendations::Engine.new(client: client, rng: Random.new(1)).mixed(watched_items: [unrated])
    assert_equal false, result[:based_on_high_ratings]
    assert_equal [501], result[:items].map { |i| i["id"] }
  end

  test "for_source excludes only matching media_type pairs and tags _recommended_by" do
    src = make_source(id: 1, tmdb_id: 100, media_type: "movie", title: "Collision Movie", user_rating: 9)
    client = FakeClient.new({
      [:movie, 100] => [
        { "id" => 200, "title" => "Rec Movie 200", "vote_average" => 5.0, "vote_count" => 50 },
        { "id" => 201, "title" => "Already In List", "vote_average" => 8.0, "vote_count" => 50 }
      ]
    })

    result = Recommendations::Engine.new(client: client).for_source(
      source_item: src,
      blocked_pairs: Set.new([[200, "tv"], [201, "movie"]])
    )

    assert_equal [200], result[:items].map { |i| i["id"] }
    assert_equal "Collision Movie", result[:items].first["_recommended_by"]
    assert_equal "movie", result[:items].first["media_type"]
  end
end
