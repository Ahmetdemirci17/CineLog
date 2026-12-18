class Watchlist::Stats
  def self.for_user(user)
    return nil unless user

    call(user.watchlists.watched.to_a)
  end

  def self.call(records)
    watched_items = Array(records).select { |item| item.respond_to?(:watched?) ? item.watched? : true }
    total_watched = watched_items.size
    return nil if total_watched.zero?

    total_minutes = 0
    movies_count = 0
    tv_count = 0
    rated_count = 0
    rating_sum = 0
    genre_counts = Hash.new(0)

    watched_items.each do |item|
      total_minutes += item.runtime.to_i
      if item.media_type == "movie"
        movies_count += 1
      elsif item.media_type == "tv"
        tv_count += 1
      end

      if item.user_rating.present?
        rated_count += 1
        rating_sum += item.user_rating.to_i
      end

      item.genres.to_s.split(",").each do |raw_genre|
        genre = raw_genre.strip
        genre_counts[genre] += 1 if genre.present?
      end
    end

    total_hours = total_minutes / 60
    days = total_hours / 24
    remaining_hours = total_hours % 24
    avg_rating = rated_count.positive? ? (rating_sum.to_f / rated_count).round(1) : nil

    total_genre_hits = genre_counts.values.sum
    top_genres = genre_counts.sort_by { |_, count| -count }.first(4).map do |genre, count|
      percentage = total_genre_hits.positive? ? ((count.to_f / total_genre_hits) * 100).round : 0
      { name: genre, count: count, percentage: percentage }
    end

    {
      total_watched: total_watched,
      movies_count: movies_count,
      tv_count: tv_count,
      total_minutes: total_minutes,
      total_hours: total_hours,
      days: days,
      remaining_hours: remaining_hours,
      rated_count: rated_count,
      avg_rating: avg_rating,
      top_genres: top_genres
    }
  end
end
