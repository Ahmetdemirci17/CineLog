require "test_helper"

class BotProtectionAndCachingTest < ActionDispatch::IntegrationTest
  setup do
    @orig_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    @user = User.create!(
      email: "botguard_#{SecureRandom.hex(4)}@example.com",
      username: "botguard_#{SecureRandom.hex(4)}",
      password: "password123",
      password_confirmation: "password123"
    )
  end

  teardown do
    Rails.cache = @orig_cache
  end

  def with_env(key, val)
    prev = ENV[key]
    val.nil? ? ENV.delete(key) : ENV[key] = val
    yield
  ensure
    prev.nil? ? ENV.delete(key) : ENV[key] = prev
  end

  def with_stubbed_method(klass, method_name, replacement)
    original = klass.instance_method(method_name)
    klass.define_method(method_name, replacement)
    yield
  ensure
    klass.define_method(method_name, original)
  end

  test "cold uncached detail pages challenge bots without calling TMDB and unlock after verify-browser" do
    tmdb_calls = 0
    fake_movie = {
      "id" => 123456,
      "title" => "Verified Movie",
      "overview" => "Test",
      "vote_average" => 8.0,
      "release_date" => "2024-01-01",
      "genres" => [],
      "credits" => { "cast" => [] },
      "videos" => { "results" => [] },
      "recommendations" => { "results" => [] }
    }

    with_env("ENABLE_BOT_CHALLENGE", "true") do
      with_stubbed_method(TmdbService, :movie_details, ->(*_args, **_opts) { tmdb_calls += 1; fake_movie }) do
        get movie_path(123456)
        assert_response :success
        assert_equal 0, tmdb_calls, "TMDB must not be called for unverified cold bot request"
        assert_includes response.body, "cl-token"
        assert_includes response.body, verify_browser_path

        token = response.body[/name="cl-token" content="([^"]+)"/, 1]
        assert token.present?

        post verify_browser_path, params: { token: "invalid-token" }
        assert_response :forbidden

        post verify_browser_path, params: { token: token }
        assert_response :no_content

        get movie_path(123456)
        assert_response :success
        assert_equal 1, tmdb_calls
        assert_includes response.body, "Verified Movie"
      end
    end
  end

  test "cached detail pages, signed-in users, and Hotwire Native clients bypass bot challenge" do
    fake_movie = {
      "id" => 654321,
      "title" => "Cached Movie",
      "overview" => "Test",
      "vote_average" => 8.1,
      "release_date" => "2024-02-01",
      "genres" => [],
      "credits" => { "cast" => [] },
      "videos" => { "results" => [] },
      "recommendations" => { "results" => [] }
    }

    with_env("ENABLE_BOT_CHALLENGE", "true") do
      # 1. Cached movie passes without cookie
      cache_key = TmdbService.cache_key_for("movie/654321", { language: "tr-TR" })
      Rails.cache.write(cache_key, fake_movie, expires_in: TmdbService::DETAIL_CACHE_TTL)
      assert TmdbService.detail_cached?("movie", 654321)

      with_stubbed_method(TmdbService, :movie_details, ->(*_args, **_opts) { fake_movie }) do
        get movie_path(654321)
        assert_response :success
        assert_includes response.body, "Cached Movie"
      end

      # 2. Hotwire Native passes uncached detail without cookie
      with_stubbed_method(TmdbService, :tv_details, ->(*_args, **_opts) { fake_movie.merge("name" => "Native TV").except("title") }) do
        get tv_show_path(999111), headers: { "User-Agent" => "CineLog/1.0 Hotwire Native Android" }
        assert_response :success
        assert_includes response.body, "Native TV"
      end

      # 3. Signed-in user passes uncached person detail
      fake_person = { "id" => 888222, "name" => "Signed In Actor", "biography" => "Bio" }
      sign_in @user
      with_stubbed_method(TmdbService, :person_details, ->(*_args, **_opts) { fake_person }) do
        with_stubbed_method(TmdbService, :person_credits, ->(*_args, **_opts) { { "cast" => [] } }) do
          get person_path(888222)
          assert_response :success
          assert_includes response.body, "Signed In Actor"
        end
      end
    end
  end

  test "visiting home page marks browser as verified for subsequent detail pages" do
    fake_movie = {
      "id" => 444555,
      "title" => "From Home Movie",
      "overview" => "Test",
      "vote_average" => 7.9,
      "release_date" => "2024-03-01",
      "genres" => [],
      "credits" => { "cast" => [] },
      "videos" => { "results" => [] },
      "recommendations" => { "results" => [] }
    }

    with_env("ENABLE_BOT_CHALLENGE", "true") do
      with_stubbed_method(TmdbService, :popular_movies, ->(*_args, **_opts) { { "results" => [], "total_pages" => 1 } }) do
        with_stubbed_method(TmdbService, :build_unique_genre_sections, ->(*_args, **_opts) { [] }) do
          get root_path
          assert_response :success
        end
      end

      with_stubbed_method(TmdbService, :movie_details, ->(*_args, **_opts) { fake_movie }) do
        get movie_path(444555)
        assert_response :success
        assert_includes response.body, "From Home Movie"
      end
    end
  end
end
