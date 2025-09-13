# app/services/ai/text_to_speech.rb
# frozen_string_literal: true
require "openai"
require "fileutils"
require "securerandom"
require "base64"

module Ai
  class TextToSpeech
    DEFAULT_MODEL = "gpt-4o-mini-tts"

    # model:       modelo TTS (ex.: "gpt-4o-mini-tts")
    # format:      "mp3" ou "wav"
    # out_dir:     pasta base; cria subpasta YYYY-MM-DD conforme episode_date
    # voice_map:   { "Eida" => "alloy", "Túrin" => "verse" } (padrão)
    # language:    "pt-BR" (alguns SDKs ignoram; ok)
    # episode_date: Date/Time p/ nome da subpasta
    # client:      OpenAI::Client (opcional)
    def initialize(model: DEFAULT_MODEL, format: "wav",
                   out_dir: "tmp/robotcast/tts",
                   voice_map: nil, language: "pt-BR",
                   episode_date: nil,
                   client: nil)
      @model     = model
      @format    = format
      @language  = language
      @voice_map = voice_map || { "Eida" => "alloy", "Túrin" => "verse" }
      @client    = client || OpenAI::Client.new

      date_folder = (episode_date || Date.today).to_date.strftime("%Y-%m-%d")
      @out_dir    = File.join(out_dir, date_folder)
      FileUtils.mkdir_p(@out_dir)
    end

    # dialog:  [{speaker:"Eida"|"Túrin"|..., text:"..."}, ...]
    # intro:   String (será falado por "Eida" no início; prefixos de fala são removidos)
    # finish:  String (será falado por "Eida" no final; prefixos de fala são removidos)
    # basename: prefixo dos arquivos gerados
    #
    # return: [{speaker:, text:, path:}, ...]
    def synthesize(dialog:, intro: nil, finish: nil,
                   basename: "robotcast-#{Time.now.strftime('%Y%m%d-%H%M%S')}")
      raise ArgumentError, "dialog must be a non-empty Array" unless dialog.is_a?(Array) && dialog.any?

      # Sequência final: intro (Eida, sem "Eida:/Túrin:" no texto) + falas do roteiro + finish (Eida)
      assembled = []
      if intro.to_s.strip.present?
        cleaned_intro = strip_speaker_prefixes(intro.to_s.strip)
        assembled << { speaker: "Eida", text: cleaned_intro } unless cleaned_intro.empty?
      end
      assembled.concat(dialog)
      if finish.to_s.strip.present?
        cleaned_finish = strip_speaker_prefixes(finish.to_s.strip)
        assembled << { speaker: "Eida", text: cleaned_finish } unless cleaned_finish.empty?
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
          fname = "#{basename}-#{slugify(speaker)}-#{label}#{part}.#{@format}"
          path  = File.join(@out_dir, fname)

          synth_chunk!(voice: voice, text: chunk, path: path)

          outputs << { speaker: speaker, text: chunk, path: path }
        end
      end

      outputs
    end

    private

    # Remove prefixos de fala no começo da string (Eida:, Túrin:, variações)
    def strip_speaker_prefixes(text)
      t = text.to_s.dup
      # Remove qualquer "Eida:" ou "Túrin:" (ou "Turin:") no início e também após quebras de linha
      t.gsub!(/(^|\n)\s*(Eida|T[úu]rin)\s*:\s*/i, "\\1")
      t.strip
    end

    def synth_chunk!(voice:, text:, path:)
      speech        = @client.audio.speech
      attempts      = 0
      instructions_ = <<~INST
        Afeto/personalidade: Um guia alegre.
        Tom: Amigável, claro e tranquilizador, criando uma atmosfera calma que faz o ouvinte se sentir confiante e confortável.
        Pronúncia: Clara, articulada e estável, garantindo que cada instrução seja facilmente compreendida, mantendo um fluxo natural e de conversa.
        Pausa: Pausas breves e intencionais após informações-chave, permitindo que o ouvinte processe e acompanhe.
        Emoção: Acolhedora e de apoio, transmitindo empatia e cuidado, garantindo que o ouvinte se sinta guiado e seguro ao longo da jornada.
        Idioma: Português (Brasil).
        SEMPRE que houver a marcação [[en]]...[[/en]], pronuncie esse trecho em INGLÊS NATIVO.
        Exemplo: [[en]]OpenAI[[/en]] DEVE soar como "Open A.I." em inglês, nunca em português.
        Regras de áudio:
        - Todo áudio deve ser entregue normalizado em -19 LUFS Integrated (se mono) ou -16 LUFS (se estéreo).
        - True Peak máximo: -1 dBTP.
        - O volume deve ser consistente em todos os trechos (intro, corpo, encerramento).
      INST

      begin
        resp =
          if speech.respond_to?(:create)
            speech.create(
              model:        @model,
              voice:        voice,
              input:        text,
              format:       @format,
              language:     @language,
              instructions: instructions_
            )
          else
            @client.audio.speech(
              model:        @model,
              voice:        voice,
              input:        text,
              format:       @format,
              language:     @language,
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
      # 0) IO-like (StringIO, File, Tempfile)
      if resp.respond_to?(:read)
        resp.rewind if resp.respond_to?(:rewind)
        return File.binwrite(path, resp.read)
      end

      # 1) String binária direta
      return File.binwrite(path, resp) if resp.is_a?(String)

      # 2) Objeto HTTP com #body
      if resp.respond_to?(:body)
        return File.binwrite(path, resp.body)
      end

      # 3) Hash / to_h (base64 ou blob)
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

      # 4) Fallback genérico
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
  end
end
