module Profiles
  class TasteMatch
    Result = Data.define(:score, :common_movies)

    def self.call(viewer_watchlists, profile_watchlists)
      my_ratings = index_rated(viewer_watchlists)
      their_ratings = index_rated(profile_watchlists)
      common_keys = my_ratings.keys & their_ratings.keys

      if common_keys.empty?
        return Result.new(score: nil, common_movies: [])
      end

      total_score = common_keys.sum do |key|
        diff = (my_ratings[key].user_rating - their_ratings[key].user_rating).abs
        [100 - (diff * 15), 10].max
      end

      common_movies = common_keys.map do |key|
        {
          watchlist: their_ratings[key],
          my_rating: my_ratings[key].user_rating,
          their_rating: their_ratings[key].user_rating
        }
      end

      Result.new(
        score: (total_score.to_f / common_keys.size).round,
        common_movies: common_movies
      )
    end

    def self.index_rated(records)
      Array(records).each_with_object({}) do |item, map|
        next if item.user_rating.nil?

        map[[item.tmdb_id, item.media_type]] = item
      end
    end
    private_class_method :index_rated
  end
end
