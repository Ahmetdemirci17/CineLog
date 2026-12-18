module Tmdb
  module Fallbacks
    module_function

    def popular_movies
      {
        "page" => 1,
        "results" => [
          {
            "id" => 157336,
            "title" => "Interstellar",
            "media_type" => "movie",
            "overview" => "İnsanlığın Dünya üzerindeki zamanı sona ererken, bir grup kaşif insanlık tarihinin en önemli görevini üstlenir.",
            "poster_path" => "/gEU2QniE6E77NI6lCU6MxlNBvIx.jpg",
            "backdrop_path" => "/xJHokMbljvjADYdit5fK5VQsXEG.jpg",
            "vote_average" => 8.4,
            "release_date" => "2014-11-05"
          },
          {
            "id" => 872585,
            "title" => "Oppenheimer",
            "media_type" => "movie",
            "overview" => "J. Robert Oppenheimer'ın nükleer silahların geliştirilmesindeki rolü ve Manhattan Projesi hikayesi.",
            "poster_path" => "/8Gxv8gSFCU0XGDykEGv7zR1n2ua.jpg",
            "backdrop_path" => "/fm6KqXpk3M2HVveHwCrBSSBaO0V.jpg",
            "vote_average" => 8.1,
            "release_date" => "2023-07-19"
          },
          {
            "id" => 693134,
            "title" => "Dune: Part Two",
            "media_type" => "movie",
            "overview" => "Paul Atreides, ailesini yok eden komploculara karşı intikam arayışındayken Chani ve Fremen'lerle birleşir.",
            "poster_path" => "/1pdfLvkbY9ohJlCjQH2CZjjYVvJ.jpg",
            "backdrop_path" => "/xOMo8BRK7PfcJv9JCnx7s5200bm.jpg",
            "vote_average" => 8.2,
            "release_date" => "2024-02-27"
          },
          {
            "id" => 27205,
            "title" => "Inception",
            "media_type" => "movie",
            "overview" => "Dom Cobb, insanların rüyalarından sırlarını çalan usta bir hırsızdır.",
            "poster_path" => "/edv5CZvWj09upOsy2Y6IwDhK8bt.jpg",
            "backdrop_path" => "/s3TBrRGB1iav7gFOCNx3H31MoES.jpg",
            "vote_average" => 8.4,
            "release_date" => "2010-07-15"
          }
        ]
      }
    end

    def popular_tv
      {
        "page" => 1,
        "results" => [
          {
            "id" => 94605,
            "name" => "Arcane",
            "media_type" => "tv",
            "overview" => "Piltover ve Zaun arasındaki çatışmada iki ikonik şampiyonun kökenleri ortaya çıkıyor.",
            "poster_path" => "/fqldf2t8ztc9aiwn3k6mlX3tvRT.jpg",
            "backdrop_path" => "/2rmK7mnchsl935x82Rp8ej7bqu5.jpg",
            "vote_average" => 8.8,
            "first_air_date" => "2021-11-06"
          },
          {
            "id" => 95557,
            "name" => "Severance",
            "media_type" => "tv",
            "overview" => "Mark Scout, çalışanlarının anılarının iş ve kişisel yaşamları arasında cerrahi olarak bölündüğü bir ekibe liderlik ediyor.",
            "poster_path" => "/3Pbt3qN6n40w2W1bKev14h6m92Z.jpg",
            "backdrop_path" => "/o6hT57Qy8e1tYw7bQ26oI5j8o3p.jpg",
            "vote_average" => 8.4,
            "first_air_date" => "2022-02-17"
          },
          {
            "id" => 1396,
            "name" => "Breaking Bad",
            "media_type" => "tv",
            "overview" => "Kanser teşhisi konan bir lise kimya öğretmeni, ailesinin geleceğini güvence altına almak için metamfetamin üretmeye başlar.",
            "poster_path" => "/ztkUQFLlC19CCMYHW9o1zWhJRNq.jpg",
            "backdrop_path" => "/tsRy63Mu5cu8etL1X7ZLyf7UP1M.jpg",
            "vote_average" => 8.9,
            "first_air_date" => "2008-01-20"
          }
        ]
      }
    end

    def trending
      movies = popular_movies["results"]
      tv = popular_tv["results"]
      {
        "page" => 1,
        "results" => (movies + tv).shuffle
      }
    end

    def search(query)
      q = query.to_s.downcase
      all_items = popular_movies["results"] + popular_tv["results"]
      filtered = all_items.select do |item|
        (item["title"] || item["name"]).to_s.downcase.include?(q) ||
          item["overview"].to_s.downcase.include?(q)
      end
      { "page" => 1, "results" => filtered, "total_results" => filtered.size }
    end

    def movie_details(id)
      movie = popular_movies["results"].find { |m| m["id"].to_i == id.to_i }
      return nil unless movie

      movie.merge({
        "runtime" => 169,
        "genres" => [{ "id" => 878, "name" => "Bilimkurgu" }, { "id" => 18, "name" => "Dram" }],
        "credits" => {
          "cast" => [
            { "id" => 10297, "name" => "Matthew McConaughey", "character" => "Joseph Cooper", "profile_path" => "/e9ZHRY54GpqWVoes99EZ1yU47.jpg" },
            { "id" => 1813, "name" => "Anne Hathaway", "character" => "Dr. Amelia Brand", "profile_path" => "/tLMA93jYfvzgvCiHGaoDiLgJv9X.jpg" },
            { "id" => 83002, "name" => "Jessica Chastain", "character" => "Murphy Cooper", "profile_path" => "/jhDIfm96uYfe49hVv1F2U2f0e0h.jpg" }
          ]
        },
        "recommendations" => {
          "results" => popular_movies["results"].reject { |m| m["id"] == movie["id"] }
        }
      })
    end

    def tv_details(id)
      show = popular_tv["results"].find { |t| t["id"].to_i == id.to_i }
      return nil unless show

      show.merge({
        "number_of_seasons" => 2,
        "number_of_episodes" => 18,
        "genres" => [{ "id" => 18, "name" => "Dram" }, { "id" => 9648, "name" => "Gizem" }],
        "credits" => {
          "cast" => [
            { "id" => 36801, "name" => "Adam Scott", "character" => "Mark Scout", "profile_path" => "/khvM0UfP8G5m5YjFfL708dJ5k.jpg" },
            { "id" => 10860, "name" => "Patricia Arquette", "character" => "Harmony Cobel", "profile_path" => "/uV84q1uK9fJ4K5Vf6q1l.jpg" }
          ]
        },
        "recommendations" => {
          "results" => popular_tv["results"].reject { |t| t["id"] == show["id"] }
        }
      })
    end

    def genres
      {
        "genres" => [
          { "id" => 878, "name" => "Bilimkurgu" },
          { "id" => 28, "name" => "Aksiyon" },
          { "id" => 18, "name" => "Dram" },
          { "id" => 12, "name" => "Macera" },
          { "id" => 53, "name" => "Gerilim" },
          { "id" => 35, "name" => "Komedi" },
          { "id" => 27, "name" => "Korku" },
          { "id" => 16, "name" => "Animasyon" },
          { "id" => 9648, "name" => "Gizem" }
        ]
      }
    end

    def discover_by_genre(_genre_id)
      all_items = popular_movies["results"]
      {
        "page" => 1,
        "results" => all_items.sort_by { |m| -m["vote_average"].to_f }
      }
    end

    def person_details(id)
      {
        "id" => id,
        "name" => "Oyuncu Bilgisi",
        "biography" => "Oyuncu biyografisi şu anda yüklenemedi.",
        "birthday" => nil,
        "place_of_birth" => nil,
        "profile_path" => nil,
        "known_for_department" => "Acting"
      }
    end

    def person_credits(_id)
      {
        "cast" => popular_movies["results"]
      }
    end
  end
end
