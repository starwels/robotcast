# frozen_string_literal: true
class BuildEpisodeJob < ApplicationJob
  queue_as :default

  # params:
  # - edition_id: processa uma edição específica; se nil, busca a mais recente via RSS
  # - tts_model:  modelo TTS a usar (default gpt-4o-mini-tts)
  # - assemble_bitrate_k: bitrate do mp3 final
  # - gap_seconds: silêncio entre falas (segundos)
  def perform(edition_id: nil, tts_model: "gpt-4o-mini-tts", assemble_bitrate_k: 192, gap_seconds: 0.5)
    Rails.logger.info("[Robotcast] BuildEpisodeJob start")

    ActiveRecord::Base.transaction do
      Rails.logger.info("[Robotcast] Fetching or finding Edition and Items")
      ed = edition_id ? Edition.find(edition_id) : fetch_and_persist_latest_edition!(limit: 50)
      raise "Edition not found" unless ed

      items = ed.items.order(:section_position)
      raise "Edition has no items" if items.empty?

      Rails.logger.info("[Robotcast] Generating Script")
      script = Ai::GenerateScript.new.call(items: items, edition: ed)

      Rails.logger.info("[Robotcast] Saving first part of Episode")
      episode = Episode.find_or_initialize_by(edition_id: ed.id)
      episode.title        = script[:title]
      episode.script       = script[:script_text]
      episode.caption      = script[:caption]
      episode.intro = script[:intro]
      episode.finish = script[:finish]
      episode.published_at = ed.published_at
      episode.save!

      Rails.logger.info("[Robotcast] Starting TTS")
      tts = Ai::TextToSpeech.new(
        model:        tts_model,
        episode_date: ed.published_at,
        voice_map:    { "Ada" => "coral", "Alan" => "verse" }
      )

      files = tts.synthesize(
        dialog:   script[:dialog],
        basename: "robotcast-#{ed.published_at.to_date}"
      )
      raise "No TTS files generated" if files.blank?

      Rails.logger.info("[Robotcast] Starting Assembler")
      assembler = Ai::AssembleEpisode.new(
        out_format:   "mp3",
        episode_date: ed.published_at
      )

      slug =  "robotcast-#{ed.published_at.to_date}"

      result = assembler.assemble(
        files:       files,
        title_slug:  slug,
        gap_seconds: gap_seconds,
        fast_copy:   false,
        bitrate_k:   assemble_bitrate_k
      )

      Rails.logger.info("[Robotcast] Updating Episode with audio file")

      episode.audio.attach(
        io: File.open(result[:out_path]),
        filename: "#{slug}.mp3",
        content_type: "audio/mpeg"
      )

      # Força atualização dos metadados (bytes/mime/duração)
      episode.refresh_audio_metadata

      # Se você ainda persiste audio_url no banco (opcional):
      episode.update!(
        audio_url: episode.audio_public_url,
        published_at: episode.published_at || Time.current
      )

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
