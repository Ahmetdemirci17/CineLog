require "faraday"
require "json"

module Tmdb
  # HTTP, concurrency-throttled, poison-proof cached adapter for TMDB API v3.
  class Client
    BASE_URL = "https://api.themoviedb.org/3"
    IMAGE_BASE_URL = "https://image.tmdb.org/t/p"
    DETAIL_CACHE_TTL = 7.days
    MAX_CONCURRENT_REQUESTS = ENV.fetch("TMDB_MAX_CONCURRENT", 4).to_i
    QUEUE_WAIT_TIMEOUT = 1.5

    class OverloadedError < StandardError; end

    @slot_mutex = Mutex.new
    @slot_cv = ConditionVariable.new
    @active_requests = 0

    def self.default_language
      I18n.locale == :en ? "en-US" : "tr-TR"
    end

    def self.cache_key_for(endpoint, params = {})
      normalized_params = params.sort_by { |k, _| k.to_s }.to_h
      "tmdb_api/#{endpoint}/#{Digest::MD5.hexdigest(normalized_params.to_json)}"
    end

    def self.detail_cached?(media_type, id, language: default_language, cache_store: Rails.cache)
      return false if id.blank?

      endpoint = case media_type.to_s
                 when "movie" then "movie/#{id}"
                 when "tv" then "tv/#{id}"
                 when "person" then "person/#{id}"
                 else return false
                 end
      cache_store.exist?(cache_key_for(endpoint, { language: language }))
    end

    def self.with_concurrency_slot
      acquired = false
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + QUEUE_WAIT_TIMEOUT

      @slot_mutex.synchronize do
        while @active_requests >= MAX_CONCURRENT_REQUESTS
          remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
          raise OverloadedError, "TMDB concurrency limit reached" if remaining <= 0

          @slot_cv.wait(@slot_mutex, remaining)
        end
        @active_requests += 1
        acquired = true
      end

      yield
    ensure
      if acquired
        @slot_mutex.synchronize do
          @active_requests -= 1
          @slot_cv.signal
        end
      end
    end

    def self.faraday_client
      Thread.current[:tmdb_faraday_client] ||= Faraday.new(url: BASE_URL) do |f|
        f.request :url_encoded
        f.adapter Faraday.default_adapter
        f.options.timeout = 4
        f.options.open_timeout = 2
      end
    end

    def self.perform_http_get(endpoint, request_params, headers)
      with_concurrency_slot do
        attempts = 0
        begin
          attempts += 1
          res = faraday_client.get(endpoint, request_params, headers)
          if !res.success? && attempts < 2 && (res.status == 429 || res.status >= 500)
            sleep(0.2)
            res = faraday_client.get(endpoint, request_params, headers)
          end
          res
        rescue Faraday::TimeoutError, Faraday::ConnectionFailed
          if attempts < 2
            Thread.current[:tmdb_faraday_client] = nil
            sleep(0.2)
            retry
          end
          raise
        end
      end
    end

    def self.poster_url(path, size: "w500")
      return nil if path.blank?
      return path if path.start_with?("http")

      "#{IMAGE_BASE_URL}/#{size}#{path}"
    end

    def self.backdrop_url(path, size: "original")
      return nil if path.blank?
      return path if path.start_with?("http")

      "#{IMAGE_BASE_URL}/#{size}#{path}"
    end

    def self.trailer_key(media_item)
      return nil unless media_item.is_a?(Hash)

      videos = media_item.dig("videos", "results") || []
      return nil if videos.empty?

      trailer = videos.find { |v| v["site"] == "YouTube" && v["type"] == "Trailer" && v["key"].present? }
      trailer ||= videos.find { |v| v["site"] == "YouTube" && v["type"] == "Teaser" && v["key"].present? }
      trailer ||= videos.find { |v| v["site"] == "YouTube" && v["key"].present? }
      trailer&.dig("key")
    end

    def initialize(api_key: nil, cache_store: nil, http_get: nil)
      @api_key = api_key || ENV["TMDB_API_KEY"] || Rails.application.credentials.dig(:tmdb, :api_key) || Rails.application.credentials.tmdb_api_key
      @cache_store = cache_store
      @http_get = http_get || self.class.method(:perform_http_get)
      self.class.faraday_client if http_get.nil?
    end

    def read_cache(key)
      resolved_cache_store.read(key)
    end

    def write_cache(key, value, expires_in: 6.hours)
      resolved_cache_store.write(key, value, expires_in: expires_in)
    end

    # Poison-proof cache wrapper: ONLY writes successful valid TMDB JSON responses to cache_store.
    def fetch(endpoint, params = {}, expires_in: 2.hours)
      cache_key = self.class.cache_key_for(endpoint, params)
      store = resolved_cache_store

      cached = store.read(cache_key)
      return cached if cached.present?

      if @api_key.blank?
        Rails.logger.warn "[TmdbService] TMDB_API_KEY is missing. Using fallback mock data."
        return yield if block_given?

        return { "results" => [] }
      end

      request_params = params.dup
      headers = { "Accept" => "application/json" }

      # Handle Bearer token (JWT) or query parameter (v3 API key)
      if @api_key.length > 50
        headers["Authorization"] = "Bearer #{@api_key}"
      else
        request_params[:api_key] = @api_key
      end

      response = @http_get.call(endpoint, request_params, headers)

      if response.success?
        parsed = JSON.parse(response.body)
        store.write(cache_key, parsed, expires_in: expires_in) if parsed.is_a?(Hash) && !parsed.key?("error")
        parsed
      else
        Rails.logger.error "[TmdbService] API Error: HTTP #{response.status} for #{endpoint}"
        block_given? ? yield : { "results" => [], "error" => "HTTP #{response.status}" }
      end
    rescue OverloadedError, Faraday::Error, JSON::ParserError => e
      Rails.logger.error "[TmdbService] Exception #{e.class}: #{e.message}"
      block_given? ? yield : { "results" => [], "error" => e.message }
    end

    # Fetches multiple [endpoint, params] requests using a bounded thread pool (max 3 threads).
    def fetch_many(requests, max_threads: 3)
      return [] if requests.empty?
      return [fetch(requests[0][0], requests[0][1])] if requests.size == 1

      results = Array.new(requests.size)
      queue = Queue.new
      requests.each_with_index { |req, idx| queue << [req, idx] }

      worker_count = [requests.size, max_threads].min
      workers = Array.new(worker_count) do
        Thread.new do
          loop do
            item = begin
              queue.pop(true)
            rescue ThreadError
              nil
            end
            break unless item

            (ep, prm), idx = item
            results[idx] = fetch(ep, prm)
          end
        end
      end
      workers.each(&:join)
      results
    end

    def popular_movies(page: 1, language: self.class.default_language)
      fetch("movie/popular", { page: page, language: language }) do
        Fallbacks.popular_movies
      end
    end

    def popular_tv(page: 1, language: self.class.default_language)
      fetch("tv/popular", { page: page, language: language }) do
        Fallbacks.popular_tv
      end
    end

    def trending(time_window: "week", page: 1, language: self.class.default_language)
      fetch("trending/all/#{time_window}", { page: page, language: language }) do
        Fallbacks.trending
      end
    end

    def trending_tv(time_window: "week", page: 1, language: self.class.default_language)
      fetch("trending/tv/#{time_window}", { page: page, language: language }) do
        Fallbacks.popular_tv
      end
    end

    def search_multi(query:, page: 1, language: self.class.default_language)
      return { "results" => [], "total_results" => 0 } if query.blank?

      fetch("search/multi", { query: query, page: page, language: language }) do
        Fallbacks.search(query)
      end
    end

    def movie_details(id, language: self.class.default_language)
      fetch_media_details("movie", id, language: language) do
        Fallbacks.movie_details(id)
      end
    end

    def tv_details(id, language: self.class.default_language)
      fetch_media_details("tv", id, language: language) do
        Fallbacks.tv_details(id)
      end
    end

    def genres(language: self.class.default_language)
      fetch("genre/movie/list", { language: language }, expires_in: DETAIL_CACHE_TTL) do
        Fallbacks.genres
      end
    end

    def person_details(id, language: self.class.default_language)
      person = fetch("person/#{id}", { language: language }, expires_in: DETAIL_CACHE_TTL) do
        Fallbacks.person_details(id)
      end

      return person if person.blank? || person["id"].blank?

      if person["biography"].blank?
        en_person = fetch("person/#{id}", { language: "en-US" }, expires_in: DETAIL_CACHE_TTL)
        if en_person.is_a?(Hash) && en_person["biography"].present?
          person["biography"] = en_person["biography"]
        end
      end

      person
    end

    def person_credits(id, language: self.class.default_language)
      fetch("person/#{id}/combined_credits", { language: language }, expires_in: DETAIL_CACHE_TTL) do
        Fallbacks.person_credits(id)
      end
    end

    def movie_recommendations(id, page: 1, language: self.class.default_language)
      fetch_recommendations_with_similar("movie", id, page: page, language: language)
    end

    def tv_recommendations(id, page: 1, language: self.class.default_language)
      fetch_recommendations_with_similar("tv", id, page: page, language: language)
    end

    private

    def resolved_cache_store
      @cache_store.respond_to?(:call) ? @cache_store.call : (@cache_store || Rails.cache)
    end

    def fetch_media_details(media_type, id, language:)
      item = fetch("#{media_type}/#{id}", { language: language }, expires_in: DETAIL_CACHE_TTL) do
        yield
      end

      return item if item.blank? || item["id"].blank?

      # Fetch credits separately without triggering TMDB's tr-TR append_to_response encoding bug
      unless item.key?("credits")
        credits = fetch("#{media_type}/#{id}/credits", { language: language }, expires_in: DETAIL_CACHE_TTL)
        item["credits"] = credits if credits.is_a?(Hash) && credits["cast"].present?
      end

      unless item.key?("recommendations")
        recommendations = fetch("#{media_type}/#{id}/recommendations", { language: language }, expires_in: DETAIL_CACHE_TTL)
        item["recommendations"] = recommendations if recommendations.is_a?(Hash) && recommendations["results"].present?
      end

      unless item.key?("videos") && item["videos"].is_a?(Hash) && item["videos"]["results"].present?
        videos = fetch("#{media_type}/#{id}/videos", { language: language }, expires_in: DETAIL_CACHE_TTL)
        if videos.is_a?(Hash) && videos["results"].present?
          item["videos"] = videos
        else
          en_videos = fetch("#{media_type}/#{id}/videos", { language: "en-US" }, expires_in: DETAIL_CACHE_TTL)
          item["videos"] = en_videos if en_videos.is_a?(Hash) && en_videos["results"].present?
        end
      end

      item
    end

    def fetch_recommendations_with_similar(media_type, id, page:, language:)
      res = fetch("#{media_type}/#{id}/recommendations", { page: page, language: language }) do
        { "results" => [] }
      end
      results = res.is_a?(Hash) ? (res["results"] || []).dup : []

      if results.size < 8
        similar = fetch("#{media_type}/#{id}/similar", { page: page, language: language }) do
          { "results" => [] }
        end
        sim_results = similar.is_a?(Hash) ? (similar["results"] || []) : []
        results = (results + sim_results).uniq { |m| m["id"] }
        res["results"] = results if res.is_a?(Hash)
      end

      res.is_a?(Hash) ? res : { "results" => [] }
    end
  end
end
