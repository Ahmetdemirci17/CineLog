require "test_helper"

class LocaleSwitchingTest < ActionDispatch::IntegrationTest
  def with_stubbed_method(klass, method_name, replacement)
    original = klass.instance_method(method_name)
    klass.define_method(method_name, replacement)
    yield
  ensure
    klass.define_method(method_name, original)
  end

  test "defaults to Turkish, switches to English via POST /locale, and switches back to Turkish" do
    fake_movie = {
      "id" => 157336,
      "title" => "Interstellar",
      "overview" => "Space epic",
      "poster_path" => "/poster.jpg",
      "backdrop_path" => "/backdrop.jpg",
      "vote_average" => 8.4,
      "release_date" => "2014-11-05"
    }
    captured_languages = []

    with_stubbed_method(TmdbService, :popular_movies, ->(*_args, page: 1, language: TmdbService.default_language, **_opts) {
      captured_languages << language
      { "results" => [ fake_movie ], "total_pages" => 1 }
    }) do
      with_stubbed_method(TmdbService, :build_unique_genre_sections, ->(*_args, **_opts) { [] }) do
        # 1. Default Turkish
        get root_path
        assert_response :success
        assert_includes response.body, 'lang="tr"'
        assert_includes response.body, "Keşfet &amp; İzle"
        assert_includes response.body, "Detayları Gör"

        # 2. Switch to English
        post locale_path, params: { locale: "en" }
        assert_response :redirect

        get root_path
        assert_response :success
        assert_includes response.body, 'lang="en"'
        assert_includes response.body, "Discover &amp; Watch"
        assert_includes response.body, "View Details"
        assert_includes response.body, "TV Shows"

        # 3. Switch back to Turkish
        post locale_path, params: { locale: "tr" }
        assert_response :redirect

        get root_path
        assert_response :success
        assert_includes response.body, 'lang="tr"'
        assert_includes response.body, "Keşfet &amp; İzle"

        # 4. Invalid locale falls back safely to Turkish
        post locale_path, params: { locale: "zz" }
        assert_response :redirect

        get root_path
        assert_response :success
        assert_includes response.body, 'lang="tr"'
      end
    end

    assert_equal [ "tr-TR", "en-US", "tr-TR", "tr-TR" ], captured_languages
  end
end
