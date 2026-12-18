class Watchlist::MetadataSync
  CACHE_TTL = 7.days

  def self.needs_sync?(watchlist)
    watchlist.tmdb_id.present? &&
      watchlist.media_type.present? &&
      (watchlist.runtime.blank? || watchlist.genres.blank?)
  end

  def self.call(watchlist, client: TmdbService.new, cache: Rails.cache, persist: false)
    return watchlist unless needs_sync?(watchlist)

    cache_key = "stats_details/#{watchlist.media_type}/#{watchlist.tmdb_id}"
    details = cache.read(cache_key)

    unless details.is_a?(Hash) && details["id"].present?
      details = watchlist.media_type == "tv" ? client.tv_details(watchlist.tmdb_id) : client.movie_details(watchlist.tmdb_id)
      cache.write(cache_key, details, expires_in: CACHE_TTL) if details.is_a?(Hash) && details["id"].present?
    end

    if details.is_a?(Hash) && details["id"].present?
      watchlist.runtime ||= watchlist.media_type == "tv" ? (details["episode_run_time"]&.first || 45) : (details["runtime"] || 100)
      watchlist.genres ||= (details["genres"] || []).map { |g| g["name"] }.join(", ")
    end

    watchlist.save if persist && watchlist.changed?
    watchlist
  rescue StandardError => e
    Rails.logger.warn("[Watchlist::MetadataSync] Failed to fetch metadata for #{watchlist.media_type}/#{watchlist.tmdb_id}: #{e.message}")
    watchlist
  end
end
