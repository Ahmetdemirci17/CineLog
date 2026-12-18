require "test_helper"

class Catalog::RankerTest < ActiveSupport::TestCase
  def movie(id:, title:, original_title: nil, vote_average: 8.0, vote_count: 5000, genre_ids: [18], release_date: "2010-05-01")
    {
      "id" => id,
      "title" => title,
      "original_title" => original_title || title,
      "vote_average" => vote_average,
      "vote_count" => vote_count,
      "genre_ids" => genre_ids,
      "release_date" => release_date
    }
  end

  def show(id:, name:, vote_average: 8.2, vote_count: 2000, genre_ids: [18], first_air_date: "2015-03-01")
    {
      "id" => id,
      "name" => name,
      "vote_average" => vote_average,
      "vote_count" => vote_count,
      "genre_ids" => genre_ids,
      "first_air_date" => first_air_date
    }
  end

  test "movie_score damps recent releases relative to proven classics at reference_date" do
    ref_date = Date.new(2026, 6, 1)
    classic = movie(id: 1, title: "Classic", vote_average: 8.4, vote_count: 4000, release_date: "1995-01-01")
    recent = movie(id: 2, title: "Recent", vote_average: 8.4, vote_count: 4000, release_date: "2026-03-01")

    assert_operator Catalog::Ranker.movie_score(classic, 18, nil, reference_date: ref_date),
                    :>,
                    Catalog::Ranker.movie_score(recent, 18, nil, reference_date: ref_date)
  end

  test "movie_genre_matches_purely? allows comedy-dramas while rejecting comedy-thrillers" do
    comedy_drama = movie(id: 1, title: "Intouchables", genre_ids: [18, 35])
    comedy_thriller = movie(id: 2, title: "Parasite", genre_ids: [35, 53, 18])

    assert Catalog::Ranker.movie_genre_matches_purely?(comedy_drama, 35)
    refute Catalog::Ranker.movie_genre_matches_purely?(comedy_thriller, 35)
  end

  test "rank_genre_movies deduplicates, filters hard exclusions, and enforces franchise diversity" do
    avengers = [
      movie(id: 1, title: "Avengers: Infinity War", original_title: "Avengers: Infinity War", vote_average: 8.4, vote_count: 30_000, genre_ids: [28]),
      movie(id: 2, title: "Avengers: Endgame", original_title: "Avengers: Endgame", vote_average: 8.35, vote_count: 29_000, genre_ids: [28]),
      movie(id: 3, title: "The Avengers", original_title: "The Avengers", vote_average: 8.3, vote_count: 28_000, genre_ids: [28])
    ]
    animated = movie(id: 99, title: "Animated Action", vote_average: 9.0, vote_count: 20_000, genre_ids: [16, 28])
    standalones = (10..30).map do |i|
      movie(id: i, title: "Action Film #{i}", original_title: "Action Film #{i}_uniq", vote_average: 8.1 - (i * 0.01), vote_count: 10_000, genre_ids: [28])
    end

    ranked = Catalog::Ranker.rank_genre_movies(avengers + [animated, avengers.first] + standalones, genre_id: 28, max_per_page: 2, per_page: 20)
    ids = ranked.map { |m| m["id"] }

    refute_includes ids, 99
    assert_equal ids.uniq.size, ids.size
    assert_operator (ids.first(20) & [1, 2, 3]).size, :<=, 2
    assert_equal 3, (ids & [1, 2, 3]).size
  end

  test "rank_top_tv tags media_type as tv and sorts by Bayesian score" do
    top = show(id: 10, name: "Breaking Bad", vote_average: 8.9, vote_count: 13_000)
    low = show(id: 11, name: "New Show", vote_average: 8.9, vote_count: 100)

    ranked = Catalog::Ranker.rank_top_tv([low, top])
    assert_equal [10, 11], ranked.map { |s| s["id"] }
    assert_equal %w[tv tv], ranked.map { |s| s["media_type"] }
    assert_nil low["media_type"], "Input hashes should not be mutated"
  end

  test "assign_unique_tv_sections prevents cross-shelf duplicates and respects exclude_ids" do
    s1 = show(id: 1, name: "Sci-Fi Drama", genre_ids: [10765, 18], vote_average: 8.7)
    s2 = show(id: 2, name: "Pure Crime", genre_ids: [80], vote_average: 8.6)
    s3 = show(id: 3, name: "Excluded Hero", genre_ids: [10765], vote_average: 9.0)

    sections = Catalog::Ranker.assign_unique_tv_sections(
      [{ id: 10765, name: "Sci-Fi" }, { id: 18, name: "Dram" }, { id: 80, name: "Suç" }],
      { 10765 => [s3, s1], 18 => [s1], 80 => [s2] },
      per_section: 10,
      exclude_ids: Set.new([3])
    )

    scifi_ids = sections.find { |s| s[:id] == 10765 }[:items].map { |i| i["id"] }
    drama_ids = sections.find { |s| s[:id] == 18 }[:items].map { |i| i["id"] }
    crime_ids = sections.find { |s| s[:id] == 80 }[:items].map { |i| i["id"] }

    assert_equal [1], scifi_ids
    assert_empty drama_ids
    assert_equal [2], crime_ids
  end
end
