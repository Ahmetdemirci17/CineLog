require "set"

# Facade composing Tmdb::Client (HTTP/cache adapter) and Catalog::Ranker (pure ranking math).
class TmdbService
  BASE_URL = Tmdb::Client::BASE_URL
  IMAGE_BASE_URL = Tmdb::Client::IMAGE_BASE_URL
  DETAIL_CACHE_TTL = Tmdb::Client::DETAIL_CACHE_TTL
  MAX_CONCURRENT_REQUESTS = Tmdb::Client::MAX_CONCURRENT_REQUESTS
  QUEUE_WAIT_TIMEOUT = Tmdb::Client::QUEUE_WAIT_TIMEOUT
  OverloadedError = Tmdb::Client::OverloadedError

  attr_reader :client, :ranker

  def self.default_language
    Tmdb::Client.default_language
  end

  def self.cache_key_for(endpoint, params = {})
    Tmdb::Client.cache_key_for(endpoint, params)
  end

  def self.detail_cached?(media_type, id, language: default_language)
    Tmdb::Client.detail_cached?(media_type, id, language: language)
  end

  def self.with_concurrency_slot(&block)
    Tmdb::Client.with_concurrency_slot(&block)
  end

  def self.poster_url(path, size: "w500")
    Tmdb::Client.poster_url(path, size: size)
  end

  def self.backdrop_url(path, size: "original")
    Tmdb::Client.backdrop_url(path, size: size)
  end

  def self.trailer_key(media_item)
    Tmdb::Client.trailer_key(media_item)
  end

  def initialize(api_key: nil, client: nil, ranker: Catalog::Ranker)
    @ranker = ranker
    @client = client || Tmdb::Client.new(
      api_key: api_key,
      cache_store: -> { cache_store },
      http_get: method(:perform_http_get)
    )
  end

  def popular_movies(page: 1, language: self.class.default_language)
    @client.popular_movies(page: page, language: language)
  end

  def popular_tv(page: 1, language: self.class.default_language)
    @client.popular_tv(page: page, language: language)
  end

  def trending(time_window: "week", page: 1, language: self.class.default_language)
    @client.trending(time_window: time_window, page: page, language: language)
  end

  def trending_tv(time_window: "week", page: 1, language: self.class.default_language)
    @client.trending_tv(time_window: time_window, page: page, language: language)
  end

  def search_multi(query:, page: 1, language: self.class.default_language)
    @client.search_multi(query: query, page: page, language: language)
  end

  def movie_details(id, language: self.class.default_language)
    @client.movie_details(id, language: language)
  end

  def tv_details(id, language: self.class.default_language)
    @client.tv_details(id, language: language)
  end

  def genres(language: self.class.default_language)
    @client.genres(language: language)
  end

  def person_details(id, language: self.class.default_language)
    @client.person_details(id, language: language)
  end

  def person_credits(id, language: self.class.default_language)
    @client.person_credits(id, language: language)
  end

  def movie_recommendations(id, page: 1, language: self.class.default_language)
    @client.movie_recommendations(id, page: page, language: language)
  end

  def tv_recommendations(id, page: 1, language: self.class.default_language)
    @client.tv_recommendations(id, page: page, language: language)
  end

  def top_rated_movies(page: 1, language: self.class.default_language)
    page_num = [[page.to_i, 1].max, 500].min
    per_page = 20
    profile = { m_base: 2500.0, c_const: 7.35 }
    cutoff_date = (Date.current - 60).to_s

    cache_key = "tmdb_bayesian_top_movies_v4/#{language}"
    ranked_pool = @client.read_cache(cache_key)

    if ranked_pool.blank?
      base_a = { without_genres: "99,10770", sort_by: "vote_count.desc", "vote_average.gte" => 7.4, "primary_release_date.lte" => cutoff_date, language: language }
      base_b = { without_genres: "99,10770", sort_by: "vote_average.desc", "vote_count.gte" => 1800, "primary_release_date.lte" => cutoff_date, language: language }
      candidates = fetch_two_tier_candidates("discover/movie", base_a, base_b, max_pages: 6)

      if candidates.any?
        ranked_pool = @ranker.rank_top_movies(candidates, per_page: per_page, max_per_page: 2, profile: profile)
        @client.write_cache(cache_key, ranked_pool, expires_in: 6.hours)
      else
        ranked_pool = Tmdb::Fallbacks.popular_movies["results"] || []
      end
    end

    paginate_pool(ranked_pool, page_num, per_page)
  end

  def top_rated_tv(page: 1, language: self.class.default_language)
    page_num = [[page.to_i, 1].max, 500].min
    per_page = 20
    profile = { m_base: 1200.0, c_const: 7.35 }
    cutoff_date = (Date.current - 60).to_s

    cache_key = "tmdb_bayesian_top_tv_v4/#{language}"
    ranked_pool = @client.read_cache(cache_key)

    if ranked_pool.blank?
      base_a = { without_genres: "10763,10764,10767", sort_by: "vote_count.desc", "vote_average.gte" => 7.4, "first_air_date.lte" => cutoff_date, language: language }
      base_b = { without_genres: "10763,10764,10767", sort_by: "vote_average.desc", "vote_count.gte" => 600, "first_air_date.lte" => cutoff_date, language: language }
      candidates = fetch_two_tier_candidates("discover/tv", base_a, base_b, max_pages: 5)

      if candidates.any?
        ranked_pool = @ranker.rank_top_tv(candidates, profile: profile)
        @client.write_cache(cache_key, ranked_pool, expires_in: 6.hours)
      else
        ranked_pool = (Tmdb::Fallbacks.popular_tv["results"] || []).map { |i| i.merge("media_type" => "tv") }
      end
    end

    paginate_pool(ranked_pool, page_num, per_page)
  end

  def discover_tv_by_genre(genre_id, page: 1, sort_by: "vote_average.desc", per_page: 20, language: self.class.default_language)
    gid = genre_id.to_i
    profile = { m_base: 900.0, c_const: 7.30 }
    cutoff_date = (Date.current - 60).to_s
    without = @ranker.tv_genre_exclusions(gid)

    cache_key = "tmdb_bayesian_tv_genre_v4/#{gid}/#{sort_by}/#{language}"
    ranked_pool = @client.read_cache(cache_key)

    if ranked_pool.blank?
      base_a = { with_genres: gid, sort_by: "vote_count.desc", "vote_average.gte" => 7.2, "first_air_date.lte" => cutoff_date, language: language }
      base_b = { with_genres: gid, sort_by: "vote_average.desc", "vote_count.gte" => 400, "first_air_date.lte" => cutoff_date, language: language }
      base_a[:without_genres] = without if without.present?
      base_b[:without_genres] = without if without.present?

      candidates = fetch_two_tier_candidates("discover/tv", base_a, base_b, max_pages: 4)
      if candidates.any?
        ranked_pool = @ranker.rank_genre_tv(candidates, genre_id: gid, profile: profile)
        @client.write_cache(cache_key, ranked_pool, expires_in: 6.hours)
      else
        ranked_pool = (Tmdb::Fallbacks.popular_tv["results"] || []).map { |i| i.merge("media_type" => "tv") }
      end
    end

    paginate_pool(ranked_pool, [page.to_i, 1].max, per_page)
  end

  def discover_by_genre(genre_id, page: 1, sort_by: "popularity.desc", per_page: 20, language: self.class.default_language)
    if sort_by.to_s.include?("vote_average")
      return discover_top_rated_weighted(genre_id, page: page, per_page: per_page, language: language)
    end

    gid = genre_id.to_i
    without = @ranker.movie_genre_exclusions(gid)
    min_votes = sort_by.to_s.include?("release_date") ? 50 : ([99, 10770].include?(gid) ? 100 : 300)

    params = {
      with_genres: gid,
      sort_by: sort_by,
      "vote_count.gte" => min_votes,
      page: page,
      language: language
    }
    params[:without_genres] = without if without.present?
    params["primary_release_date.lte"] = Date.current.to_s if sort_by.to_s.include?("release_date")

    res = @client.fetch("discover/movie", params) do
      Tmdb::Fallbacks.discover_by_genre(gid)
    end

    if res.is_a?(Hash) && res["results"].is_a?(Array)
      res = res.merge("results" => @ranker.filter_genre_movies(res["results"], genre_id: gid))
    end

    res
  end

  def build_unique_genre_sections(featured_genres, per_section: 15, exclude_ids: Set.new, language: self.class.default_language)
    pools_by_gid = featured_genres.each_with_object({}) do |genre, acc|
      gid = genre[:id].to_i
      res = discover_top_rated_weighted(gid, page: 1, per_page: 60, language: language)
      acc[gid] = res["results"] || []
    end

    @ranker.assign_unique_movie_sections(featured_genres, pools_by_gid, per_section: per_section, exclude_ids: exclude_ids)
  end

  def build_unique_tv_genre_sections(featured_genres, per_section: 15, exclude_ids: Set.new, language: self.class.default_language)
    pools_by_gid = featured_genres.each_with_object({}) do |genre, acc|
      gid = genre[:id].to_i
      res = discover_tv_by_genre(gid, page: 1, sort_by: "vote_average.desc", per_page: 50, language: language)
      acc[gid] = res["results"] || []
    end

    @ranker.assign_unique_tv_sections(featured_genres, pools_by_gid, per_section: per_section, exclude_ids: exclude_ids)
  end

  private

  def cache_store
    Rails.cache
  end

  def perform_http_get(endpoint, request_params, headers)
    Tmdb::Client.perform_http_get(endpoint, request_params, headers)
  end

  def fetch_two_tier_candidates(endpoint, base_a, base_b, max_pages:)
    first_responses = @client.fetch_many([
      [endpoint, base_a.merge(page: 1)],
      [endpoint, base_b.merge(page: 1)]
    ])
    candidates = first_responses.flat_map { |r| r.is_a?(Hash) ? (r["results"] || []) : [] }

    wave2 = []
    max_p1 = first_responses[0].is_a?(Hash) ? [first_responses[0]["total_pages"].to_i, max_pages].min : 0
    max_p2 = first_responses[1].is_a?(Hash) ? [first_responses[1]["total_pages"].to_i, max_pages].min : 0
    (2..max_p1).each { |p| wave2 << [endpoint, base_a.merge(page: p)] }
    (2..max_p2).each { |p| wave2 << [endpoint, base_b.merge(page: p)] }
    candidates.concat(@client.fetch_many(wave2).flat_map { |r| r.is_a?(Hash) ? (r["results"] || []) : [] }) if wave2.any?
    candidates
  end

  def paginate_pool(ranked_pool, page_num, per_page)
    offset = (page_num - 1) * per_page
    {
      "page" => page_num,
      "results" => ranked_pool.slice(offset, per_page) || [],
      "total_pages" => [(ranked_pool.size / per_page.to_f).ceil, 1].max,
      "total_results" => ranked_pool.size
    }
  end

  def discover_top_rated_weighted(genre_id, page: 1, per_page: 20, language: self.class.default_language)
    gid = genre_id.to_i
    page_num = [[page.to_i, 1].max, 500].min
    without = @ranker.movie_genre_exclusions(gid)
    cutoff_date = (Date.current - 60).to_s
    profile = @ranker.genre_ranking_profile(gid)

    cache_key = "tmdb_bayesian_top_pool_v6/genre_#{gid}/#{language}"
    ranked_pool = @client.read_cache(cache_key)

    if ranked_pool.blank?
      base_common = {
        with_genres: gid,
        "with_runtime.gte" => profile[:min_runtime],
        "primary_release_date.lte" => cutoff_date,
        language: language
      }
      base_common[:without_genres] = without if without.present?

      set_a_base = base_common.merge(sort_by: "vote_count.desc", "vote_average.gte" => profile[:min_avg], "vote_count.gte" => profile[:tier1_votes])
      set_b_base = base_common.merge(sort_by: "vote_average.desc", "vote_count.gte" => profile[:tier1_votes])
      set_c_base = base_common.merge(sort_by: "vote_average.desc", "vote_count.gte" => profile[:tier2_votes])

      first_wave = @client.fetch_many([
        ["discover/movie", set_a_base.merge(page: 1)],
        ["discover/movie", set_b_base.merge(page: 1)],
        ["discover/movie", set_c_base.merge(page: 1)]
      ])
      candidates = first_wave.flat_map { |r| r.is_a?(Hash) ? (r["results"] || []) : [] }

      second_wave_reqs = []
      max_a = first_wave[0].is_a?(Hash) ? [first_wave[0]["total_pages"].to_i, 6].min : 0
      max_b = first_wave[1].is_a?(Hash) ? [first_wave[1]["total_pages"].to_i, 6].min : 0
      max_c = first_wave[2].is_a?(Hash) ? [first_wave[2]["total_pages"].to_i, 4].min : 0
      (2..max_a).each { |p| second_wave_reqs << ["discover/movie", set_a_base.merge(page: p)] }
      (2..max_b).each { |p| second_wave_reqs << ["discover/movie", set_b_base.merge(page: p)] }
      (2..max_c).each { |p| second_wave_reqs << ["discover/movie", set_c_base.merge(page: p)] }

      if second_wave_reqs.any?
        candidates.concat(@client.fetch_many(second_wave_reqs).flat_map { |r| r.is_a?(Hash) ? (r["results"] || []) : [] })
      end

      if candidates.any?
        ranked_pool = @ranker.rank_genre_movies(candidates, genre_id: gid, profile: profile, max_per_page: 2, per_page: 20)
        @client.write_cache(cache_key, ranked_pool, expires_in: 6.hours) if ranked_pool.present?
      else
        ranked_pool = Tmdb::Fallbacks.discover_by_genre(gid)["results"] || []
      end
    end

    cont_base = {
      with_genres: gid,
      sort_by: "vote_average.desc",
      "with_runtime.gte" => profile[:min_runtime],
      "vote_count.gte" => profile[:continuation_votes],
      "vote_average.gte" => 6.6,
      "primary_release_date.lte" => cutoff_date,
      language: language
    }
    cont_base[:without_genres] = without if without.present?
    base_res = @client.fetch("discover/movie", cont_base.merge(page: 1))

    raw_total = base_res.is_a?(Hash) && base_res["total_results"].present? ? base_res["total_results"].to_i : 0
    total_results = [raw_total, ranked_pool.size].max
    total_pages = [[(total_results / per_page.to_f).ceil, 1].max, 500].min

    offset = (page_num - 1) * per_page
    results = if offset < ranked_pool.size
      slice = (ranked_pool.slice(offset, per_page) || []).dup
      if slice.size < per_page && total_results > ranked_pool.size
        pool_ids = ranked_pool.each_with_object(Set.new) { |m, s| s.add(m["id"]) }
        extra = fetch_continuation_movies(
          gid: gid,
          cont_base: cont_base,
          skip_unseen: 0,
          needed: per_page - slice.size,
          exclude_ids: pool_ids,
          first_page_res: base_res
        )
        slice.concat(extra)
      end
      slice
    elsif total_results > ranked_pool.size
      pool_ids = ranked_pool.each_with_object(Set.new) { |m, s| s.add(m["id"]) }
      continuation_offset = [offset - ranked_pool.size, 0].max
      fetch_continuation_movies(
        gid: gid,
        cont_base: cont_base,
        skip_unseen: continuation_offset,
        needed: per_page,
        exclude_ids: pool_ids,
        first_page_res: base_res
      )
    else
      []
    end

    {
      "page" => page_num,
      "results" => results,
      "total_pages" => total_pages,
      "total_results" => total_results
    }
  end

  def fetch_continuation_movies(gid:, cont_base:, skip_unseen:, needed:, exclude_ids:, first_page_res: nil)
    return [] if needed <= 0

    collected = []
    skipped = 0
    max_tmdb_pages = first_page_res.is_a?(Hash) ? [[first_page_res["total_pages"].to_i, 1].max, 60].min : 15
    current_page = 1

    while current_page <= max_tmdb_pages && collected.size < needed
      res = current_page == 1 && first_page_res.is_a?(Hash) ? first_page_res : @client.fetch("discover/movie", cont_base.merge(page: current_page))
      break unless res.is_a?(Hash) && res["results"].is_a?(Array) && res["results"].any?

      res["results"].each do |movie|
        next if exclude_ids.include?(movie["id"])
        next if @ranker.movie_genre_hard_excluded?(movie, gid)

        if skipped < skip_unseen
          skipped += 1
        else
          collected << movie
          break if collected.size >= needed
        end
      end

      current_page += 1
    end

    collected
  end
end
