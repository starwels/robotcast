class FeedsController < ApplicationController
  layout false

  def robotcast
    @podcast_title       = "RobotCast"
    @podcast_description = "Um giro diário pelas notícias mais quentes de tecnologia, com roteiro gerado por IA e apresentação leve."
    @podcast_site        = "https://seu-dominio.com/robotcast"
    @podcast_owner_name  = "Seu Nome / Sua Empresa"
    @podcast_owner_email = "contato@seu-dominio.com"
    @podcast_image_url   = "https://seu-cdn.com/podcasts/robotcast-cover-3000.png" # 1400–3000px, 1:1
    @language            = "pt-BR"
    @category            = "Technology"
    @author              = "Robotcast"
    @explicit            = false

    @episodes = Episode.where.not(audio_url: nil).order(published_at: :desc).limit(100)

    expires_in 60.seconds, public: true
    response.headers["Content-Type"] = "application/rss+xml; charset=utf-8"
    render template: "feeds/robotcast"
  end
end
