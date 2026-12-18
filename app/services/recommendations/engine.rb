require "set"

module Recommendations
  # Assembles mixed and single-source TMDB recommendations without ActiveRecord I/O callbacks.
  class Engine
    def self.parse_source_param(raw_source, raw_type = nil)
      str = raw_source.to_s
      if str.include?(":")
        parsed_type, parsed_id = str.split(":", 2)
        return [parsed_id, %w[movie tv].include?(parsed_type) ? parsed_type : nil]
      end
      [str, %w[movie tv].include?(raw_type) ? raw_type : nil]
    end

    def self.mixed_for_user(user, client: TmdbService.new, media_type: nil, limit: 15, max_sources: 6, exclude_ids: Set.new, watchlists: nil)
      return { items: [], sources: [], based_on_high_ratings: false } unless user

      if watchlists
        watched_items = watchlists.select(&:watched?).sort_by do |w|
          [w.watched_at ? w.watched_at.to_f : 0.0, w.updated_at ? w.updated_at.to_f : 0.0]
        end.reverse
        blocked_pairs = watchlists.to_set { |w| [w.tmdb_id, w.media_type] }
      else
        watched_items = user.watchlists.watched.to_a
        blocked_pairs = user.watchlists.pluck(:tmdb_id, :media_type).to_set
      end

      new(client: client).mixed(
        watched_items: watched_items,
        blocked_pairs: blocked_pairs,
        media_type: media_type,
        limit: limit,
        max_sources: max_sources,
        exclude_ids: exclude_ids
      )
    end

    def self.for_user_source(user, raw_source:, raw_type: nil, client: TmdbService.new, limit: 30, watched_items: nil, blocked_pairs: nil)
      return { items: [], source: nil } unless user

      source_id, source_type = parse_source_param(raw_source, raw_type)

      source_item = if watched_items.respond_to?(:where)
        scope = source_type ? watched_items.where(media_type: source_type) : watched_items
        scope.find_by(tmdb_id: source_id)
      elsif watched_items
        watched_items.find { |w| w.tmdb_id.to_i == source_id.to_i && (source_type.nil? || w.media_type == source_type) }
      else
        scope = user.watchlists.watched
        scope = scope.where(media_type: source_type) if source_type
        scope.find_by(tmdb_id: source_id)
      end

      pairs = blocked_pairs || user.watchlists.pluck(:tmdb_id, :media_type).to_set
      new(client: client).for_source(source_item: source_item, blocked_pairs: pairs, limit: limit)
    end

    def initialize(client: TmdbService.new, rng: Random)
      @client = client
      @rng = rng
    end

    def mixed(watched_items:, blocked_pairs: Set.new, media_type: nil, limit: 15, max_sources: 6, exclude_ids: Set.new)
      watched_list = Array(watched_items)
      watched_list = watched_list.select { |w| w.media_type == media_type.to_s } if %w[movie tv].include?(media_type.to_s)
      return { items: [], sources: [], based_on_high_ratings: false } if watched_list.empty?

      high_rated = watched_list.select { |w| w.user_rating.to_i >= 8 }
      good_rated = watched_list.select { |w| w.user_rating.to_i >= 7 }
      unrated = watched_list.select { |w| w.user_rating.nil? }

      candidate_pool, based_on_high = if high_rated.size >= 2
        [high_rated, true]
      elsif good_rated.any?
        [(good_rated + unrated.first(2)).uniq, true]
      elsif unrated.any?
        [unrated, false]
      else
        [watched_list.sort_by { |w| -w.user_rating.to_i }.first(3), false]
      end

      chosen_sources = weighted_sample_sources(candidate_pool, max_sources)
      blocked_ids = Set.new(exclude_ids.map(&:to_i))

      per_source_items = {}
      chosen_sources.each do |src|
        per_source_items[source_key(src)] = fetch_and_filter_for_source(
          src,
          blocked_pairs: blocked_pairs,
          blocked_ids: blocked_ids,
          min_vote_average: 5.8
        )
      end

      interleaved = []
      seen = Set.new
      max_len = per_source_items.values.map(&:size).max || 0
      (0...max_len).each do |idx|
        chosen_sources.each do |src|
          candidate = per_source_items[source_key(src)]&.[](idx)
          next unless candidate

          key = [candidate["id"].to_i, candidate["media_type"]]
          next if seen.include?(key)

          seen.add(key)
          interleaved << candidate
          break if interleaved.size >= limit
        end
        break if interleaved.size >= limit
      end

      {
        items: interleaved.first(limit),
        sources: chosen_sources,
        based_on_high_ratings: based_on_high
      }
    end

    def for_source(source_item:, blocked_pairs: Set.new, limit: 30, exclude_ids: Set.new)
      return { items: [], source: nil } unless source_item

      blocked_ids = Set.new(exclude_ids.map(&:to_i))
      items = fetch_and_filter_for_source(
        source_item,
        blocked_pairs: blocked_pairs,
        blocked_ids: blocked_ids,
        min_vote_average: nil
      )

      {
        items: items.first(limit),
        source: source_item
      }
    end

    private

    def source_key(src)
      src.respond_to?(:id) && src.id ? src.id : src.object_id
    end

    def fetch_and_filter_for_source(src, blocked_pairs:, blocked_ids:, min_vote_average:)
      res = src.media_type == "tv" ? @client.tv_recommendations(src.tmdb_id) : @client.movie_recommendations(src.tmdb_id)
      raw_items = res.is_a?(Hash) ? (res["results"] || []) : []

      raw_items.filter_map do |item|
        next unless item.is_a?(Hash) && item["id"].present?

        iid = item["id"].to_i
        mtype = (item["media_type"].presence || src.media_type).to_s
        next if blocked_pairs.include?([iid, mtype]) || blocked_ids.include?(iid)

        if min_vote_average && item.key?("vote_average") && item["vote_count"].to_i > 0
          next if item["vote_average"].to_f < min_vote_average
        end

        item.merge("_recommended_by" => src.title, "media_type" => mtype)
      end
    end

    def weighted_sample_sources(pool, count)
      return pool.shuffle(random: @rng) if pool.size <= count

      remaining = pool.dup
      picked = []
      count.times do
        break if remaining.empty?

        weights = remaining.map do |w|
          r = w.user_rating.to_i
          r >= 7 ? ((r - 5) ** 2) : 3
        end
        total_w = weights.sum.to_f
        target = @rng.rand * total_w
        running = 0.0
        chosen_idx = 0
        weights.each_with_index do |weight, idx|
          running += weight
          if target <= running
            chosen_idx = idx
            break
          end
        end
        picked << remaining.delete_at(chosen_idx)
      end
      picked
    end
  end
end
