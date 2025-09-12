# frozen_string_literal: true
require "fileutils"
require "open3"
require "securerandom"

module Ai
  class AssembleEpisode
    # out_format: "mp3" ou "wav"
    def initialize(out_dir: "tmp/robotcast/episodes",
                   out_format: "mp3",
                   episode_date: nil)

      date_folder = (episode_date || Date.today).to_date.strftime("%Y-%m-%d")
      @out_dir    = File.join(out_dir, date_folder)
      @out_format = out_format

      FileUtils.mkdir_p(@out_dir)
    end

    # files:       [{path:, speaker:, text:}, ...]  (como retorno do TTS)
    # title_slug:  nome base do arquivo final (sem extensão)
    # intro_path:  áudio opcional de introdução
    # outro_path:  áudio opcional de encerramento
    # gap_seconds: silêncio entre falas (Float)
    # fast_copy:   true => concat "copy" (exige codecs idênticos); false => reencode seguro
    # bitrate_k:   bitrate alvo no encode MP3 (ignorado em WAV)
    #
    # Retorna: { out_path:, duration_s: Float }
    def assemble(files:, title_slug: "robotcast-#{Time.now.strftime('%Y%m%d-%H%M%S')}",
                 intro_path: nil, outro_path: nil, riff_path: "tmp/robotcast/riff.mp3",
                 gap_seconds: 0.2, fast_copy: false, bitrate_k: 192)

      raise ArgumentError, "files vazios" if files.nil? || files.empty?

      # Sequência final: [intro] + falas + [outro] com silêncio entre falas
      sequence = []
      sequence << { path: intro_path } if intro_path

      files.each_with_index do |f, i|
        sequence << { path: f[:path] }

        # depois da primeira fala, insere o riff
        if i == 0 && riff_path
          sequence << { path: riff_path }
        end

        sequence << { path: mk_silence(gap_seconds) } if gap_seconds.to_f > 0 && i < files.size - 1
      end

      sequence << { path: outro_path } if outro_path
      sequence << { path: riff_path } if riff_path && File.exist?(riff_path)

      out_path = File.join(@out_dir, "#{title_slug}.#{@out_format}")

      paths = sequence.map { |h| h[:path] }

      if fast_copy
        # rápido, sem reencode – requer TUDO com o mesmo codec/sample rate/channels
        concat_copy(paths, out_path)
      else
        # seguro – aplica micro-fade, limpeza, normaliza loudness
        concat_reencode(paths, out_path, bitrate_k: bitrate_k)
      end

      { out_path: out_path, duration_s: probe_duration(out_path) }
    end

    private

    # Gera arquivo de silêncio temporário (mp3 ou wav conforme @out_format)
    def mk_silence(seconds)
      raise ArgumentError, "seconds must be > 0" unless seconds.to_f > 0
      dir  = Dir.mktmpdir("robotcast-sil")
      # gere sempre WAV para estabilidade
      path = File.join(dir, "silence-#{(seconds.to_f * 1000).to_i}.wav")

      run!([
             "ffmpeg", "-y",
             "-f", "lavfi",
             "-t", seconds.to_s,
             "-i", "anullsrc=r=44100:cl=stereo",
             "-ar", "44100", "-ac", "2",
             path
           ])
      path
    end

    # Concatenação rápida (sem reencode) – exige codecs idênticos
    def concat_copy(paths, out_path)
      list_file = build_concat_list(paths)
      cmd = [
        "ffmpeg", "-y",
        "-f", "concat", "-safe", "0",
        "-i", list_file,
        "-c", "copy",
        out_path
      ]
      run!(cmd)
    ensure
      FileUtils.rm_f(list_file) if list_file
    end

    # Concatenação segura com:
    # - micro-fade in/out em cada parte
    # - highpass/lowpass leves
    # - resample estável + limiter suave
    # - normalização EBU R128 no master final
    def concat_reencode(paths, out_path, bitrate_k:)
      tmp_dir = Dir.mktmpdir("robotcast-enc")

      # Filtro por parte: micro-fade, EQ leve e formato fixo (sem aresample async)
      per_part_af = [
        "afade=t=in:st=0:d=0.01",
        "areverse,afade=t=in:st=0:d=0.01,areverse",
        "highpass=f=60,lowpass=f=16000",
        "aformat=sample_fmts=s16:sample_rates=44100:channel_layouts=stereo",
        "alimiter=limit=0.98"
      ].join(",")

      # Reencode de cada parte (inclui os WAVs de silêncio)
      encoded = paths.map.with_index do |p, i|
        epath = File.join(tmp_dir, "part-%03d.#{@out_format}" % (i + 1))
        cmd = [
          "ffmpeg", "-y",
          "-i", p,
          "-ar", "44100", "-ac", "2",
          "-af", per_part_af
        ]
        cmd += ["-b:a", "#{bitrate_k}k"] if @out_format == "mp3"
        cmd << epath
        run!(cmd)
        epath
      end

      # Concat copy (tudo já está uniforme)
      list_file   = build_concat_list(encoded)
      concat_path = File.join(tmp_dir, "concat.#{@out_format}")
      run!([
             "ffmpeg", "-y",
             "-f", "concat", "-safe", "0",
             "-i", list_file,
             "-c", "copy",
             concat_path
           ])

      # Master final: normalização de loudness e limiter
      master_filters = [
        "loudnorm=I=-16:TP=-1.5:LRA=11:print_format=summary",
        "aformat=sample_fmts=s16:sample_rates=44100:channel_layouts=stereo",
        "alimiter=limit=0.98"
      ].join(",")

      final_tmp  = File.join(tmp_dir, "mastered.#{@out_format}")
      cmd_master = ["ffmpeg", "-y", "-i", concat_path, "-af", master_filters]
      cmd_master += ["-b:a", "#{bitrate_k}k"] if @out_format == "mp3"
      cmd_master << final_tmp
      run!(cmd_master)

      FileUtils.mv(final_tmp, out_path)
    ensure
      FileUtils.rm_f(list_file) if defined?(list_file) && list_file
      FileUtils.rm_rf(tmp_dir)  if defined?(tmp_dir)  && tmp_dir
    end

    # Cria arquivo de lista para o concat demuxer do ffmpeg
    def build_concat_list(paths)
      dir   = Dir.mktmpdir("robotcast-list")
      fpath = File.join(dir, "concat.txt")
      File.open(fpath, "w") do |f|
        paths.each do |p|
          # ffmpeg exige path entre aspas simples; escapar aspas simples internas
          f.puts "file '#{p.gsub("'", %q(\\\'))}'"
        end
      end
      fpath
    end

    # Executa comando e levanta erro com stderr em caso de falha
    def run!(cmd)
      stdout, stderr, status = Open3.capture3(*cmd)
      unless status.success?
        raise "ffmpeg failed (#{status.exitstatus}): #{cmd.join(' ')}\n#{stderr}"
      end
      stdout
    end

    # Mede duração (segundos float) com ffprobe
    def probe_duration(path)
      cmd = [
        "ffprobe",
        "-v", "error",
        "-show_entries", "format=duration",
        "-of", "default=noprint_wrappers=1:nokey=1",
        path
      ]
      out = run!(cmd).to_s.strip
      out.empty? ? nil : out.to_f
    rescue
      nil
    end
  end
end
