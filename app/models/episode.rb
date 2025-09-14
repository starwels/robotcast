class Episode < ApplicationRecord
  belongs_to :edition

  has_one_attached :audio

  validates :title,  presence: true
  validates :script, presence: true
  
  def audio_public_url
    return nil unless audio.attached?
    # Em dev com DiskService isso gera URL estável sob /rails/active_storage/blobs/...
    # Em produção com S3 gera URL assinada e expira; prefira usar CDN público ou uma rota proxy (ver abaixo).
    Rails.application.routes.url_helpers.rails_blob_url(audio, only_path: false)
  end

  def refresh_audio_metadata
    return unless audio.attached?
    update_columns(
      audio_bytes: audio.blob.byte_size,
      audio_mime:  audio.blob.content_type.presence || "audio/mpeg"
    )
    # Duração via ffprobe (se disponível no host)
    secs = probe_duration_via_ffprobe(audio)
    update_column(:duration_seconds, secs) if secs
  rescue => e
    Rails.logger.warn("[Episode##{id}] metadata error: #{e.class}: #{e.message}")
  end

  private

  def probe_duration_via_ffprobe(att)
    path = ActiveStorage::Blob.service.send(:path_for, att.blob.key) rescue nil
    return nil unless path && File.exist?(path)
    out = IO.popen(["ffprobe","-v","error","-show_entries","format=duration","-of","default=noprint_wrappers=1:nokey=1", path], &:read).to_s.strip
    out.present? ? out.to_f.round : nil
  end
end
