require "set"

module Catalog
  # Pure in-process catalog ranking, genre purity, franchise diversity, and cross-shelf deduplication.
  module Ranker
    module_function

    def movie_genre_exclusions(genre_id)
      case genre_id.to_i
      when 35 # Komedi -> Exclude Thriller, Horror, War, Animation, Documentary, TV Movie (keep Drama 18!)
        "53,27,10752,16,99,10770"
      when 27 # Korku -> Exclude Animation, Family, Romance, War, Documentary, TV Movie
        "16,10751,10749,10752,99,10770"
      when 80 # Suç -> Exclude Animation, Family, Horror, Sci-Fi, Documentary, TV Movie (keep Fantasy 14 & Comedy 35!)
        "16,10751,27,878,99,10770"
      when 10749 # Romantik -> Exclude Horror, Thriller, Crime, Action, Animation, Documentary, TV Movie (keep Sci-Fi 878!)
        "27,53,80,28,16,99,10770"
      when 99 # Belgesel -> Exclude Music concert films & TV specials
        "10402,10770"
      when 16 # Animasyon -> Exclude Documentary & TV specials
        "99,10770"
      when 10751 # Aile -> Exclude Horror, Thriller, Crime, War, Documentary
        "27,53,80,10752,99"
      when 10770 # TV Film
        "99"
      when 28, 12, 878, 14, 18, 53, 9648, 10752, 36, 37, 10402 # Live-action genres -> Exclude Animation, Documentary, TV Movie
        "16,99,10770"
      else
        nil
      end
    end

    def movie_genre_excluded_ids(genre_id)
      str = movie_genre_exclusions(genre_id)
      return [] if str.blank?

      str.split(",").map(&:to_i)
    end

    def movie_genre_hard_excluded?(movie, genre_id)
      gids = (movie["genre_ids"] || []).map(&:to_i)
      return false if gids.empty?

      (gids & movie_genre_excluded_ids(genre_id)).any?
    end

    def tv_genre_exclusions(genre_id)
      case genre_id.to_i
      when 35 # Komedi -> Exclude Crime, War & Politics, Mystery, Talk/News/Reality
        "80,10768,9648,10763,10764,10767"
      when 80 # Suç -> Exclude Animation, Kids, Comedy, Talk/Reality
        "16,10762,35,10763,10764,10767"
      when 18, 9648 # Dram / Gizem -> Exclude Kids, Talk/Reality
        "10762,10763,10764,10767"
      else
        "10763,10764,10767"
      end
    end

    # Ensure the target genre is an authentic primary/core genre of the movie, not a minor 3rd/4th sub-tag.
    def movie_genre_matches_purely?(movie, genre_id)
      gid = genre_id.to_i
      gids = (movie["genre_ids"] || []).map(&:to_i)
      return true if gids.empty?
      return false unless gids.include?(gid)
      return false if movie_genre_hard_excluded?(movie, gid)

      idx = gids.index(gid)
      return false if idx.nil? || idx >= 3

      case gid
      when 35
        return true if idx == 0

        idx == 1 && gids.size == 2 && (gids & [28, 878, 14]).empty?
      when 27
        return false if gids.include?(35) && idx > 0 && gids.size > 2

        idx <= 1
      when 10749
        idx <= 1 || (idx == 2 && (gids & [18, 35, 878]).size >= 2)
      when 28, 18
        idx <= 1
      else
        idx <= 2
      end
    end

    def tv_genre_matches_purely?(show, genre_id)
      gid = genre_id.to_i
      gids = (show["genre_ids"] || []).map(&:to_i)
      return true if gids.empty?
      return false unless gids.include?(gid)

      case gid
      when 35
        return false if (gids & [80, 10768, 9648]).any?

        gids[0..1].include?(35)
      when 80
        return false if (gids & [16, 10762, 35]).any?

        gids[0..1].include?(80)
      else
        gids[0..2].include?(gid)
      end
    end

    # Genre-calibrated Bayesian parameters matched to TMDB's actual vote distribution.
    def genre_ranking_profile(genre_id)
      case genre_id.to_i
      when 99, 10770
        { m_base: 400.0, tier1_votes: 220, tier2_votes: 90, continuation_votes: 40, min_avg: 7.1, c_const: 7.25, min_runtime: 45 }
      when 10752, 36, 37, 10402
        { m_base: 900.0, tier1_votes: 500, tier2_votes: 220, continuation_votes: 100, min_avg: 7.1, c_const: 7.30, min_runtime: 65 }
      when 35, 10749
        { m_base: 2300.0, tier1_votes: 900, tier2_votes: 400, continuation_votes: 180, min_avg: 7.0, c_const: 7.25, min_runtime: 65 }
      when 27, 9648, 10751
        { m_base: 1500.0, tier1_votes: 900, tier2_votes: 400, continuation_votes: 180, min_avg: 7.0, c_const: 7.25, min_runtime: 65 }
      when 16
        { m_base: 2200.0, tier1_votes: 1400, tier2_votes: 600, continuation_votes: 250, min_avg: 7.2, c_const: 7.35, min_runtime: 60 }
      else
        { m_base: 2200.0, tier1_votes: 1400, tier2_votes: 600, continuation_votes: 250, min_avg: 7.2, c_const: 7.35, min_runtime: 65 }
      end
    end

    def genre_affinity_adjustment(movie, target_genre_id)
      return 0.0 if target_genre_id.nil?

      gid = target_genre_id.to_i
      gids = (movie["genre_ids"] || []).map(&:to_i)
      return 0.0 if gids.empty?

      idx = gids.index(gid)
      return -0.50 if idx.nil?

      adj = if gids.size == 1
        0.18
      elsif idx == 0 && gids.size == 2
        0.13
      elsif idx == 0
        0.08
      elsif idx == 1 && gids.size == 2
        0.06
      elsif idx == 1
        0.0
      elsif idx == 2 && ((gid == 878 && (gids - [878, 12, 18]).empty?) || (gid == 10752 && (gids - [10752, 18, 36]).empty?))
        0.03
      else
        -0.09
      end

      case gid
      when 28
        adj -= 0.18 if (gids & [878, 14]).any?
      when 12
        adj -= 0.20 if gids.include?(28) && gids.include?(878)
      when 35
        adj -= 0.14 if (gids & [80, 28, 12, 878, 9648]).any?
        adj -= 0.14 if gids.include?(18) && idx > 0 && gids.size >= 3
      when 10749
        adj -= 0.12 if idx >= 2 && gids.include?(35)
      when 53
        adj -= 0.16 if gids.first == 28 && (gids & [878, 12, 14]).any?
      when 18
        adj -= 0.15 if (gids & [28, 878, 12, 14]).size >= 2
      end

      adj
    end

    def tv_genre_affinity_adjustment(show, target_genre_id)
      return 0.0 if target_genre_id.nil?

      gid = target_genre_id.to_i
      gids = (show["genre_ids"] || []).map(&:to_i)
      return 0.0 if gids.empty?

      idx = gids.index(gid)
      return -0.50 if idx.nil?

      adj = gids.size == 1 ? 0.16 : (idx == 0 ? 0.10 : (idx == 1 ? 0.03 : -0.07))
      adj -= 0.14 if gid == 18 && (gids & [10765, 10759]).any?
      adj
    end

    def effective_confidence_threshold(item, m_base, reference_date: Date.current)
      raw_date = (item["release_date"].presence || item["first_air_date"]).to_s
      return m_base if raw_date.blank?

      release_date = Date.parse(raw_date)
      age_days = (reference_date - release_date).to_i
      if age_days < 365
        m_base * 2.2
      elsif age_days < 730
        m_base * 1.35
      else
        m_base
      end
    rescue ArgumentError
      m_base
    end

    def movie_score(item, target_genre_id = nil, profile = nil, reference_date: Date.current)
      prof = profile || (target_genre_id ? genre_ranking_profile(target_genre_id) : { m_base: 2200.0, c_const: 7.35 })
      v = item["vote_count"].to_f
      r = item["vote_average"].to_f
      m_eff = effective_confidence_threshold(item, prof[:m_base].to_f, reference_date: reference_date)
      c_val = prof[:c_const].to_f

      base = ((v / (v + m_eff)) * r) + ((m_eff / (v + m_eff)) * c_val)
      base + genre_affinity_adjustment(item, target_genre_id)
    end

    def tv_score(show, target_genre_id = nil, profile = { m_base: 900.0, c_const: 7.30 }, reference_date: Date.current)
      v = show["vote_count"].to_f
      r = show["vote_average"].to_f
      m_eff = effective_confidence_threshold(show, profile[:m_base].to_f, reference_date: reference_date)
      c_val = profile[:c_const].to_f

      base = ((v / (v + m_eff)) * r) + ((m_eff / (v + m_eff)) * c_val)
      base + tv_genre_affinity_adjustment(show, target_genre_id)
    end

    def franchise_key(movie)
      orig = movie["original_title"].to_s.strip
      loc = movie["title"].to_s.strip
      source = if orig.include?(":")
        orig
      elsif loc.include?(":")
        loc
      else
        orig.presence || loc
      end
      return nil if source.blank?

      norm = source.downcase
      norm = norm.sub(/\A(the|a|an)\s+/i, "")

      if norm =~ /\A(harry potter|indiana jones|pirates of the caribbean|planet of the apes|fast & furious|mission: impossible|lord of the rings|star wars|james bond|john wick|toy story|back to the future|spider-man|avengers|godfather|dark knight|matrix|alien|terminator|rocky|rambo|mad max|jurassic park|jurassic world|hunger games|twilight|bourne|oceans|hangover|kung fu panda|shrek|how to train your dragon|ice age|despicable me|guardians of the galaxy|captain america|iron man|thor|deadpool|x-men|batman|superman)\b/i
        return Regexp.last_match(1).downcase
      end

      root = norm.split(/\s*[:–—]\s*|\s+-\s+/).first.to_s.strip
      root = root.sub(/\s+(part|vol\.?|volume|chapter|episode|bölüm)\s+([ivx]+|\d+|one|two|three|four|five)\z/i, "")
      root = root.sub(/\s+([2-9]|ii|iii|iv|v|vi|vii)\z/i, "")
      root = root.gsub(/[^[:alnum:]\s]/, " ").squeeze(" ").strip

      root.length >= 4 ? root : "#{norm}_#{movie['id']}"
    end

    def apply_franchise_diversity(sorted_movies, max_per_page: 2, per_page: 20)
      return sorted_movies if sorted_movies.size <= max_per_page

      remaining = sorted_movies.dup
      output = []

      while remaining.any?
        page_bucket = []
        counts = Hash.new(0)
        deferred = []

        remaining.each do |movie|
          if page_bucket.size < per_page
            fkey = franchise_key(movie)
            if fkey.nil? || counts[fkey] < max_per_page
              page_bucket << movie
              counts[fkey] += 1 if fkey
            else
              deferred << movie
            end
          else
            deferred << movie
          end
        end

        if page_bucket.empty?
          output.concat(deferred)
          break
        end

        output.concat(page_bucket)
        remaining = deferred
      end

      output
    end

    def rank_top_movies(candidates, per_page: 20, max_per_page: 2, profile: { m_base: 2500.0, c_const: 7.35 }, reference_date: Date.current)
      unique_movies = candidates.uniq { |m| m["id"] }
      return [] if unique_movies.empty?

      sorted = unique_movies.sort_by do |m|
        [-movie_score(m, nil, profile, reference_date: reference_date), -m["vote_count"].to_i, m["id"].to_i]
      end
      apply_franchise_diversity(sorted, max_per_page: max_per_page, per_page: per_page)
    end

    def rank_top_tv(candidates, profile: { m_base: 1200.0, c_const: 7.35 }, reference_date: Date.current)
      unique_shows = candidates.uniq { |t| t["id"] }
      return [] if unique_shows.empty?

      unique_shows
        .map { |item| item.merge("media_type" => "tv") }
        .sort_by { |t| [-movie_score(t, nil, profile, reference_date: reference_date), -t["vote_count"].to_i, t["id"].to_i] }
    end

    def rank_genre_movies(candidates, genre_id:, profile: nil, max_per_page: 2, per_page: 20, reference_date: Date.current)
      gid = genre_id.to_i
      prof = profile || genre_ranking_profile(gid)
      unique_movies = candidates.uniq { |m| m["id"] }
      return [] if unique_movies.empty?

      valid_movies = unique_movies.reject { |m| movie_genre_hard_excluded?(m, gid) }
      pure_movies = valid_movies.select { |m| movie_genre_matches_purely?(m, gid) }
      pure_movies = valid_movies if pure_movies.empty? || (pure_movies.size < 8 && valid_movies.size >= 15)

      sorted = pure_movies.sort_by do |m|
        [-movie_score(m, gid, prof, reference_date: reference_date), -m["vote_count"].to_i, m["id"].to_i]
      end
      apply_franchise_diversity(sorted, max_per_page: max_per_page, per_page: per_page)
    end

    def filter_genre_movies(movies, genre_id:)
      gid = genre_id.to_i
      valid = movies.reject { |m| movie_genre_hard_excluded?(m, gid) }
      pure = valid.select { |m| movie_genre_matches_purely?(m, gid) }
      pure.size >= 6 ? pure : valid
    end

    def rank_genre_tv(candidates, genre_id:, profile: { m_base: 900.0, c_const: 7.30 }, reference_date: Date.current)
      gid = genre_id.to_i
      unique_shows = candidates.uniq { |t| t["id"] }
      return [] if unique_shows.empty?

      filtered = unique_shows.select { |t| tv_genre_matches_purely?(t, gid) }
      filtered = unique_shows if filtered.empty?
      filtered
        .map { |item| item.merge("media_type" => "tv") }
        .sort_by { |t| [-tv_score(t, gid, profile, reference_date: reference_date), -t["vote_count"].to_i, t["id"].to_i] }
    end

    def assign_unique_movie_sections(featured_genres, pools_by_genre_id, per_section: 15, exclude_ids: Set.new)
      assign_unique_sections(
        featured_genres,
        pools_by_genre_id,
        per_section: per_section,
        exclude_ids: exclude_ids,
        affinity_method: :genre_affinity_adjustment,
        diversify: true
      )
    end

    def assign_unique_tv_sections(featured_genres, pools_by_genre_id, per_section: 15, exclude_ids: Set.new)
      assign_unique_sections(
        featured_genres,
        pools_by_genre_id,
        per_section: per_section,
        exclude_ids: exclude_ids,
        affinity_method: :tv_genre_affinity_adjustment,
        diversify: false
      )
    end

    def assign_unique_sections(featured_genres, pools_by_genre_id, per_section:, exclude_ids:, affinity_method:, diversify:)
      seen_ids = Set.new(exclude_ids.map(&:to_i))
      pools = {}
      rank_positions = {}

      featured_genres.each do |genre|
        gid = genre[:id].to_i
        list = (pools_by_genre_id[gid] || []).reject { |item| seen_ids.include?(item["id"].to_i) }
        pools[gid] = list
        rank_positions[gid] = list.each_with_index.to_h { |item, idx| [item["id"].to_i, idx] }
      end

      featured_ids = featured_genres.map { |g| g[:id].to_i }
      best_genre_for_item = {}

      pools.each do |_gid, list|
        list.each do |item|
          item_id = item["id"].to_i
          next if best_genre_for_item.key?(item_id)

          competing_gids = featured_ids.select { |fgid| rank_positions[fgid].key?(item_id) }
          best_genre_for_item[item_id] = competing_gids.max_by do |fgid|
            [public_send(affinity_method, item, fgid), -rank_positions[fgid][item_id]]
          end
        end
      end

      featured_genres.map do |genre|
        gid = genre[:id].to_i
        assigned = (pools[gid] || []).select do |item|
          item_id = item["id"].to_i
          best_genre_for_item[item_id] == gid && !seen_ids.include?(item_id)
        end
        selected = diversify ? apply_franchise_diversity(assigned, max_per_page: 1, per_page: per_section).first(per_section) : assigned.first(per_section)
        selected.each { |item| seen_ids.add(item["id"].to_i) }

        {
          id: genre[:id],
          name: genre[:name],
          items: selected
        }
      end
    end
  end
end
