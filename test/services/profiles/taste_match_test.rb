require "test_helper"

class Profiles::TasteMatchTest < ActiveSupport::TestCase
  Entry = Data.define(:tmdb_id, :media_type, :user_rating, :title)

  test "returns nil score and empty common_movies when no common rated items exist" do
    mine = [Entry.new(tmdb_id: 1, media_type: "movie", user_rating: 9, title: "A")]
    theirs = [
      Entry.new(tmdb_id: 1, media_type: "tv", user_rating: 9, title: "TV A"),
      Entry.new(tmdb_id: 2, media_type: "movie", user_rating: 8, title: "B"),
      Entry.new(tmdb_id: 1, media_type: "movie", user_rating: nil, title: "Unrated A")
    ]

    result = Profiles::TasteMatch.call(mine, theirs)
    assert_nil result.score
    assert_empty result.common_movies
  end

  test "computes compatibility score with floor of 10 and separates movie vs tv namespaces" do
    mine = [
      Entry.new(tmdb_id: 10, media_type: "movie", user_rating: 10, title: "Exact"),
      Entry.new(tmdb_id: 20, media_type: "movie", user_rating: 9, title: "Close"),
      Entry.new(tmdb_id: 30, media_type: "tv", user_rating: 10, title: "Opposite")
    ]
    theirs = [
      Entry.new(tmdb_id: 10, media_type: "movie", user_rating: 10, title: "Exact"), # 100
      Entry.new(tmdb_id: 20, media_type: "movie", user_rating: 8, title: "Close"),  # 85
      Entry.new(tmdb_id: 30, media_type: "tv", user_rating: 1, title: "Opposite")   # max(100 - 135, 10) = 10
    ]

    result = Profiles::TasteMatch.call(mine, theirs)
    assert_equal 65, result.score
    assert_equal 3, result.common_movies.size
    assert_equal 10, result.common_movies.first[:my_rating]
    assert_equal 10, result.common_movies.first[:their_rating]
  end
end
