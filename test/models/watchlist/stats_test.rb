require "test_helper"

class Watchlist::StatsTest < ActiveSupport::TestCase
  Item = Data.define(:media_type, :runtime, :user_rating, :genres, :watched?)

  test "returns nil when there are no watched records" do
    assert_nil Watchlist::Stats.call([])
    planned = Item.new(media_type: "movie", runtime: 120, user_rating: nil, genres: "Dram", watched?: false)
    assert_nil Watchlist::Stats.call([planned])
  end

  test "aggregates counts, multi-day runtime, average rating, and top 4 genres in a single pass" do
    records = [
      Item.new(media_type: "movie", runtime: 1500, user_rating: 10, genres: "Dram, Bilimkurgu, Aksiyon", watched?: true),
      Item.new(media_type: "movie", runtime: 120, user_rating: 8, genres: "Dram, Gerilim", watched?: true),
      Item.new(media_type: "tv", runtime: 60, user_rating: nil, genres: "Dram, Suç, Gizem", watched?: true),
      Item.new(media_type: "movie", runtime: 200, user_rating: 1, genres: "Korku", watched?: false)
    ]

    stats = Watchlist::Stats.call(records)

    assert_equal 3, stats[:total_watched]
    assert_equal 2, stats[:movies_count]
    assert_equal 1, stats[:tv_count]
    assert_equal 1680, stats[:total_minutes]
    assert_equal 28, stats[:total_hours]
    assert_equal 1, stats[:days]
    assert_equal 4, stats[:remaining_hours]
    assert_equal 2, stats[:rated_count]
    assert_equal 9.0, stats[:avg_rating]

    assert_equal 4, stats[:top_genres].size
    assert_equal "Dram", stats[:top_genres].first[:name]
    assert_equal 3, stats[:top_genres].first[:count]
    assert_equal 38, stats[:top_genres].first[:percentage]
  end

  test "handles watched items without ratings" do
    records = [Item.new(media_type: "tv", runtime: 45, user_rating: nil, genres: nil, watched?: true)]
    stats = Watchlist::Stats.call(records)

    assert_equal 0, stats[:rated_count]
    assert_nil stats[:avg_rating]
    assert_empty stats[:top_genres]
  end
end
