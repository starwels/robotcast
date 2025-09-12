# frozen_string_literal: true
class BuildEpisodeJob < ApplicationJob
  queue_as :default

  # params:
  # - edition_id: processa uma edição específica; se nil, busca a mais recente via RSS
  # - tts_model:  modelo TTS a usar (default gpt-4o-mini-tts)
  # - assemble_bitrate_k: bitrate do mp3 final
  # - gap_seconds: silêncio entre falas (segundos)
  def perform(edition_id: nil, tts_model: "gpt-4o-mini-tts", assemble_bitrate_k: 192, gap_seconds: 0.5)
    Rails.logger.info("[Robotcast] BuildEpisodeJob start edition_id=#{edition_id.inspect}")

    ActiveRecord::Base.transaction do
      ed = edition_id ? Edition.find(edition_id) : fetch_and_persist_latest_edition!(limit: 50)
      raise "Edition not found" unless ed

      items = ed.items.order(:section_position)
      raise "Edition has no items" if items.empty?

      # 1) Gera o roteiro cobrindo TODAS as notícias/bullets
      script = Ai::GenerateScript.new.call(items: items, edition: ed)
      
      # 2) Persiste/atualiza o episódio (fase texto)
      episode = Episode.find_or_initialize_by(edition_id: ed.id)
      episode.title        = script[:title]
      episode.script       = script[:script_text]
      episode.caption      = script[:caption]
      episode.intro = script[:intro]
      episode.finish = script[:finish]
      episode.published_at = ed.published_at
      episode.save!

      # 3) TTS (fala inicial = caption pela Eida + diálogo completo)
      tts = Ai::TextToSpeech.new(
        model:        tts_model,
        episode_date: ed.published_at,
        voice_map:    { "Eida" => "alloy", "Túrin" => "verse" }
      )

      files = tts.synthesize(
        dialog:   script[:dialog],
        basename: "robotcast-#{ed.published_at.to_date}"
      )
      raise "No TTS files generated" if files.blank?

      # 4) Montagem final
      assembler = Ai::AssembleEpisode.new(
        out_format:   "mp3",
        episode_date: ed.published_at
      )

      result = assembler.assemble(
        files:       files,
        title_slug:  "robotcast-#{ed.published_at.to_date}",
        gap_seconds: gap_seconds,
        fast_copy:   false,
        bitrate_k:   assemble_bitrate_k
      )

      # 5) Atualiza episódio com o caminho do áudio
      episode.update!(audio_path: result[:out_path])

      Rails.logger.info("[Robotcast] BuildEpisodeJob done edition=#{ed.id} episode=#{episode.id} audio=#{episode.audio_path} duration=#{result[:duration_s]}s")
      episode
    end
  rescue OpenAI::Errors::RateLimitError => e
    Rails.logger.warn("[Robotcast] Rate limited: #{e.class}: #{e.message}")
    raise
  rescue => e
    Rails.logger.error("[Robotcast] FAILED: #{e.class}: #{e.message}\n#{e.backtrace&.first(8)&.join("\n")}")
    raise
  end

  private

  # Busca a edição mais recente via RSS e persiste; retorna Edition
  def fetch_and_persist_latest_edition!(limit: 50)
    payload = Clients::Techpresso.new.call(limit: limit)
    raise "Techpresso payload empty" if payload.blank? || payload[:items].blank?

    ed = nil
    ActiveRecord::Base.transaction do
      ed = SaveEdition.new.call(payload)
      payload[:items].each do |h|
        SaveItem.new.call(edition: ed, item_hash: h)
      end
    end
    ed
  end
end
