# app/services/ai/text_to_speech.rb
# frozen_string_literal: true
require "openai"
require "fileutils"
require "securerandom"
require "base64"
require "open3"

module Ai
  class TextToSpeech
    DEFAULT_MODEL = "gpt-4o-mini-tts"

    # model:       modelo TTS (ex.: "gpt-4o-mini-tts")
    # format:      "mp3" ou "wav"
    # out_dir:     pasta base; cria subpasta YYYY-MM-DD conforme episode_date
    # voice_map:   { "Ada" => "alloy", "Túrin" => "verse" } (padrão)
    # language:    "pt-BR" (alguns SDKs ignoram; ok)
    # episode_date: Date/Time p/ nome da subpasta
    # speed:       float (velocidade de fala do TTS, se suportado)
    # client:      OpenAI::Client (opcional)
    def initialize(model: DEFAULT_MODEL, format: "wav",
                   out_dir: "tmp/robotcast/tts",
                   voice_map: nil, language: "pt-BR",
                   episode_date: nil,
                   speed: 0.85,
                   client: nil)
      @model     = model
      @format    = format
      @language  = language
      @voice_map = voice_map || { "Ada" => "alloy", "Túrin" => "verse" }
      @client    = client || OpenAI::Client.new
      @speed     = speed

      date_folder = (episode_date || Date.today).to_date.strftime("%Y-%m-%d")
      @out_dir    = File.join(out_dir, date_folder)
      FileUtils.mkdir_p(@out_dir)
    end

    # dialog:  [{speaker:"Ada"|"Túrin"|..., text:"..."}, ...]
    # intro:   String (será falado por "Ada" no início; prefixos de fala são removidos)
    # finish:  String (será falado por "Ada" no final; prefixos de fala são removidos)
    # basename: prefixo dos arquivos gerados
    #
    # return: [{speaker:, text:, path:}, ...] (path aponta para o WAV normalizado)
    def synthesize(dialog:, intro: nil, finish: nil,
                   basename: "robotcast-#{Time.now.strftime('%Y%m%d-%H%M%S')}")
      raise ArgumentError, "dialog must be a non-empty Array" unless dialog.is_a?(Array) && dialog.any?

      # Sequência final: intro (Ada) + falas + finish (Ada)
      assembled = []
      if intro.to_s.strip.present?
        cleaned_intro = strip_speaker_prefixes(intro.to_s.strip)
        assembled << { speaker: "Ada", text: cleaned_intro } unless cleaned_intro.empty?
      end
      assembled.concat(dialog)
      if finish.to_s.strip.present?
        cleaned_finish = strip_speaker_prefixes(finish.to_s.strip)
        assembled << { speaker: "Ada", text: cleaned_finish } unless cleaned_finish.empty?
      end

      idx = 0
      outputs = []

      assembled.each do |line|
        speaker = line[:speaker].to_s.strip
        text    = line[:text].to_s
        next if speaker.empty? || text.empty?

        voice  = pick_voice_for(speaker)
        chunks = chunk_text(text, max_chars: 4000)

        chunks.each_with_index do |chunk, part_i|
          idx += 1
          label = "%03d" % idx
          part  = chunks.size > 1 ? "-p%02d" % (part_i + 1) : ""
          raw_name = "#{basename}-#{slugify(speaker)}-#{label}#{part}.#{@format}"
          raw_path = File.join(@out_dir, raw_name)

          # 1) gera o arquivo bruto do TTS
          synth_chunk!(voice: voice, text: chunk, path: raw_path)

          # 2) normaliza e força formato consistente (WAV mono 48k, s16)
          final_path = raw_path.sub(/(\.wav|\.mp3)\z/i, ".final.wav")
          # Mono = true -> alvo -19 LUFS; se mudar para stereo, recomendo -16 LUFS
          normalize_to_lufs!(raw_path, final_path, lufs: -19.0, tp: -1.5, mono: true)

          outputs << { speaker: speaker, text: chunk, path: final_path }
        end
      end

      outputs
    end

    private

    # Remove prefixos de fala no começo da string (Ada:, Túrin:, variações)
    def strip_speaker_prefixes(text)
      t = text.to_s.dup
      t.gsub!(/(^|\n)\s*(Ada|T[úu]rin)\s*:\s*/i, "\\1")
      t.strip
    end

    def synth_chunk!(voice:, text:, path:)
      speech        = @client.audio.speech
      attempts      = 0
      instructions_ = <<~INST
        Affect/Personality: A cheerful guide.
        Tone: Friendly, clear, and reassuring, creating a calm atmosphere that makes the listener feel confident and comfortable.
        Pronunciation: Clear, articulate, and stable, ensuring every instruction is easy to understand while keeping a natural conversational flow.
        Pauses: Short, intentional pauses after key information, allowing the listener to process and follow along.
        Emotion: Warm and supportive, conveying empathy and care, making the listener feel guided and safe throughout the journey.
        Language: English.
      INST

      begin
        resp =
          if speech.respond_to?(:create)
            speech.create(
              model:        @model,
              voice:        voice,
              input:        text,
              format:       @format,
              speed:        @speed,
              instructions: instructions_
            )
          else
            @client.audio.speech(
              model:        @model,
              voice:        voice,
              input:        text,
              format:       @format,
              speed:        @speed,
              instructions: instructions_
            )
          end

        write_audio_file(resp, path)
        path
      rescue OpenAI::Errors::RateLimitError, OpenAI::Errors::InternalServerError => e
        attempts += 1
        raise e if attempts > 3
        sleep(0.5 * attempts) # backoff simples
        retry
      end
    end

    def write_audio_file(resp, path)
      if resp.respond_to?(:read)
        resp.rewind if resp.respond_to?(:rewind)
        return File.binwrite(path, resp.read)
      end

      return File.binwrite(path, resp) if resp.is_a?(String)

      if resp.respond_to?(:body)
        return File.binwrite(path, resp.body)
      end

      h = resp.is_a?(Hash) ? resp : (resp.respond_to?(:to_h) ? (resp.to_h rescue nil) : nil)
      if h
        b64 = h["data"] || h[:data] ||
              h.dig("audio", "data") || h.dig(:audio, :data) ||
              h.dig("choices", 0, "message", "audio", "data")
        return File.binwrite(path, Base64.decode64(b64)) if b64.is_a?(String)

        blob = h["content"] || h[:content] || h["audio"] || h[:audio]
        return File.binwrite(path, blob) if blob.is_a?(String)

        raise "TTS: formato inesperado (keys=#{h.keys.inspect})"
      end

      File.binwrite(path, resp.to_s)
    end

    def pick_voice_for(speaker)
      @voice_map[speaker] || @voice_map.values.first || "alloy"
    end

    def chunk_text(text, max_chars:)
      return [text] if text.length <= max_chars
      sentences = text.split(/(?<=[\.\!\?])\s+/)
      chunks, current = [], ""
      sentences.each do |s|
        if (current + " " + s).strip.length > max_chars
          chunks << current.strip unless current.strip.empty?
          current = s
        else
          current = current.empty? ? s : "#{current} #{s}"
        end
      end
      chunks << current.strip unless current.strip.empty?
      chunks
    end

    def slugify(str)
      str.downcase.gsub(/[^\p{Alnum}]+/u, "-").gsub(/^-+|-+$/, "")
    end

    # --- Normalização por LUFS por chunk ---
    # Saída final: WAV mono (ou estéreo se mono=false), 48kHz, s16, alvo LUFS e TP
    def normalize_to_lufs!(in_path, out_path, lufs:, tp:, mono: true)
      # Cadeia: decodifica -> formata -> loudnorm -> limiter suave -> micro-fades
      af = [
        "aformat=sample_fmts=fltp:channel_layouts=#{mono ? 'mono' : 'stereo'}",
        "aresample=48000",
        "loudnorm=I=#{lufs}:LRA=11:TP=#{tp}:linear=true:print_format=summary",
        "alimiter=limit=0.98",
        "afade=t=in:st=0:d=0.03",
        "areverse,afade=t=in:st=0:d=0.03,areverse"
      ].join(",")

      cmd = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-i", in_path,
        "-map", "0:a:0",
        "-af", af,
        "-ac", (mono ? "1" : "2"),
        "-ar", "48000",
        "-sample_fmt", "s16",
        "-c:a", "pcm_s16le",
        out_path
      ]
      run_ffmpeg!(cmd)
      out_path
    end

    def run_ffmpeg!(cmd)
      stdout, stderr, status = Open3.capture3(*cmd)
      raise "ffmpeg failed (#{status.exitstatus}): #{cmd.join(' ')}\n#{stderr}" unless status.success?
      stdout
    end
  end
end
