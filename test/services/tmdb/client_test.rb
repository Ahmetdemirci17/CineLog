require "test_helper"

class Tmdb::ClientTest < ActiveSupport::TestCase
  FakeResponse = Struct.new(:status, :body) do
    def success?
      status >= 200 && status < 300
    end
  end

  test "fetch caches valid hashes and uses Bearer vs query api_key auth" do
    cache = ActiveSupport::Cache::MemoryStore.new
    calls = []
    http_get = lambda do |endpoint, params, headers|
      calls << [endpoint, params, headers]
      FakeResponse.new(200, JSON.generate({ "results" => [{ "id" => 42, "title" => "Arrival" }] }))
    end

    v3_client = Tmdb::Client.new(api_key: "short_v3_key", cache_store: cache, http_get: http_get)
    first = v3_client.fetch("movie/popular", { page: 1 })
    second = v3_client.fetch("movie/popular", { page: 1 })

    assert_equal 42, first.dig("results", 0, "id")
    assert_equal first, second
    assert_equal 1, calls.size
    assert_equal "short_v3_key", calls.first[1][:api_key]
    assert_nil calls.first[2]["Authorization"]

    jwt_key = "x" * 60
    jwt_client = Tmdb::Client.new(api_key: jwt_key, cache_store: cache, http_get: http_get)
    jwt_client.fetch("movie/popular", { page: 2 })
    assert_equal "Bearer #{jwt_key}", calls.last[2]["Authorization"]
    assert_nil calls.last[1][:api_key]
  end

  test "fetch does not cache HTTP errors or timeouts and returns fallback" do
    cache = ActiveSupport::Cache::MemoryStore.new
    fail_mode = :http_503
    http_get = lambda do |_endpoint, _params, _headers|
      case fail_mode
      when :http_503 then FakeResponse.new(503, "{}")
      when :timeout then raise Faraday::TimeoutError, "timed out"
      else FakeResponse.new(200, JSON.generate({ "id" => 7, "title" => "Recovered" }))
      end
    end

    client = Tmdb::Client.new(api_key: "test_key", cache_store: cache, http_get: http_get)

    err1 = client.fetch("movie/7", { language: "tr-TR" }) { { "fallback" => true } }
    assert_equal({ "fallback" => true }, err1)
    refute Tmdb::Client.detail_cached?("movie", 7, language: "tr-TR", cache_store: cache)

    fail_mode = :timeout
    err2 = client.fetch("movie/7", { language: "tr-TR" })
    assert_equal "timed out", err2["error"]
    refute Tmdb::Client.detail_cached?("movie", 7, language: "tr-TR", cache_store: cache)

    fail_mode = :ok
    ok = client.fetch("movie/7", { language: "tr-TR" })
    assert_equal "Recovered", ok["title"]
    assert Tmdb::Client.detail_cached?("movie", 7, language: "tr-TR", cache_store: cache)
  end

  test "fetch uses fallback when api_key is blank" do
    cache = ActiveSupport::Cache::MemoryStore.new
    called = false
    client = Tmdb::Client.new(api_key: "", cache_store: cache, http_get: ->(*) { called = true })

    res = client.popular_movies
    assert_not called
    assert res["results"].any?
  end

  test "poster_url, backdrop_url, and trailer_key format media metadata" do
    assert_nil Tmdb::Client.poster_url("")
    assert_equal "https://example.com/a.jpg", Tmdb::Client.poster_url("https://example.com/a.jpg")
    assert_equal "https://image.tmdb.org/t/p/w185/abc.jpg", Tmdb::Client.poster_url("/abc.jpg", size: "w185")
    assert_equal "https://image.tmdb.org/t/p/original/bg.jpg", Tmdb::Client.backdrop_url("/bg.jpg")

    item = {
      "videos" => {
        "results" => [
          { "site" => "YouTube", "type" => "Teaser", "key" => "teaser1" },
          { "site" => "YouTube", "type" => "Trailer", "key" => "trailer1" }
        ]
      }
    }
    assert_equal "trailer1", Tmdb::Client.trailer_key(item)
  end
end
