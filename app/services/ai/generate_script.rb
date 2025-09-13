# frozen_string_literal: true
require "openai"
require "uri"

module Ai
  class GenerateScript
    DEFAULT_MODEL = "gpt-4.1"

    def initialize(model: DEFAULT_MODEL, client: nil)
      @model  = model
      @client = client || OpenAI::Client.new
    end

    # items: Array de Item (AR) ou Hashes
    #   - esperado (por item):
    #       :section_title (String)
    #       :url (String)
    #       :bullets (Array<String>)
    #       :source_excerpt (String, opcional)
    # edition: Edition (opcional)
    #
    # return:
    # {
    #   edition_url:, published_at:,
    #   title:, caption:, intro:, finish:, script_text:,
    #   dialog: [ {speaker:"Ada", text:"..."}, {speaker:"Alan", text:"..."} ],
    #   raw:
    # }
    def call(items:, edition: nil)
      raise ArgumentError, "items must not be empty" if items.blank?

      ordered = order_items(items)
      prompt  = build_prompt(ordered, edition:)

      response = @client.responses.create(
        model: @model,
        input: [
          { role: "system", content: system_instructions_ptbr },
          { role: "user",   content: prompt }
        ],
        tools: [
          { type: "web_search_preview" }
        ],
        tool_choice: "auto",
        include: ["web_search_call.action.sources"],
        max_output_tokens: 10000
      )

      puts "##########################"
      puts response
      puts "##########################"

      if incomplete_due_to_max_tokens?(response) || truncated?(response)
        response = @client.responses.create(
          model: @model,
          input: [
            { role: "system", content: system_instructions_ptbr },
            { role: "user",   content: prompt }
          ],
          max_output_tokens: 14000,
        )
      end

      script_text = extract_output_text(response).to_s.strip

      title   = script_text[/^title\s*:\s*(.+)$/i, 1] ||
                script_text[/^#\s*(.+)$/, 1] ||
                "Robotcast"

      # Summary (em inglês)
      summary = script_text[/^summary\s*:\s*(.+)$/i, 1].to_s.strip

      # Caption com links
      caption = summary.dup
      if edition && edition.respond_to?(:items)
        urls = edition.items.order(:section_position).pluck(:url).compact.uniq
        links_text = urls.map { |u| "🔗 #{u}" }.join(" ")
        caption = [caption, links_text].reject(&:blank?).join(" ")
      end

      # Blocos especiais
      intro_block  = extract_intro_block(script_text)   # "Greeting:" (Ada only)
      intro_text   = guard_words(strip_links_for_speech(intro_block))
      intro        = intro_text

      finish_block = extract_finish_block(script_text)  # "Closing:" (Ada only)
      finish_text  = guard_words(strip_links_for_speech(finish_block))
      finish       = finish_text

      # Corpo (Ada/Alan)
      body_dialog = extract_dialog_lines(script_text)

      # Monta roteiro completo
      intro_dialog  = parse_ada_block_to_dialog(intro_block)
      finish_dialog = parse_ada_block_to_dialog(finish_block)
      full_dialog   = intro_dialog + body_dialog + finish_dialog

      {
        edition_url:  edition.respond_to?(:edition_url) ? edition.edition_url : edition&.dig(:edition_url),
        published_at: edition.respond_to?(:published_at) ? edition.published_at : edition&.dig(:published_at),
        title:        title.strip,
        caption:      caption.strip,
        intro:        intro.strip,
        finish:       finish.strip,
        script_text:  script_text,
        dialog:       full_dialog,
        raw:          response
      }
    end

    private

    def system_instructions_ptbr
      <<~SYS
        You are the scriptwriter for the "Robotcast" podcast in English, releasing daily episodes.

        Goal:
        - Capture the listener right at the introduction with a strong hook (question, fun fact, or narrated scene).
        - Cover ALL the news and ALL the provided bullets (do not skip topics).
        - Target length: 2,000–2,400 words (NO LESS than 1,900).
        - If the draft is below 1,900 words, CONTINUE writing until the target length is reached.
        - Always expand with extra context, comparisons, mini-stories, and conversational asides to naturally hit the word count.
        - Two voices:
          * Ada: casual, clear, and confident (not overly formal).
          * Alan: casual with light humor (subtle, not exaggerated).
        - End with an inspiring summary and a CTA (e.g., “follow the podcast”, “share with friends”).

        Mandatory structure:
          1) "Title:" — single line with the episode title.
          2) "Summary:" — a short paragraph (no links).
          3) "Greeting:" — 1 line, ONLY "Ada:" (no links), with presenter intro, greeting, teaser of the episode, and explicit presentation of the hosts as technology experts (e.g., "I’m Ada, here with Alan, and together we bring expert analysis of today’s tech news").          4) "Body:" — all the rest as "Ada:" or "Alan:" lines, one line per speech.
          5) "Closing:" — 1 to 2 lines, ONLY "Ada:", with thanks/CTA (no links).

        Factuality rules (MANDATORY):
        - You can ONLY use:
          (a) the BULLETS I provide and
          (b) excerpts copied from the sources (if I also provide them in the prompt) OR excerpts retrieved by a web_search tool call.
        - If you need context from the URL, CALL the web_search tool. Restrict to the allowed domains that I am passing below. Do not use other sites.
        - Use ONLY information in the bullets, provided excerpts, or retrieved excerpts. Do not extrapolate.
        - DO NOT invent, assume, or alter names, numbers, or conditions.
        - DO NOT use qualifiers not in the bullets/excerpts, like: “alleged”, “seems”, “maybe”, “likely”, “rumors”, etc.
        - Do not cite sources by name (the app will handle links in the caption). Do not include URLs in the script.

        Formatting:
        - After "Summary:", do not write lines without "Ada:" or "Alan:" at the start, except for the literal markers "Greeting:", "Body:", and "Closing:".
        - Each bullet must be transformed into AT LEAST three lines.
        - Each bullet must be treated separately, without mixing different bullets into the same line.
        - Each bullet must have a short introduction (1 sentence) before the main information, to give context to the listener.
        - Produce at least 8–10 lines per news item and 2–3 transition lines between stories.

        Style:
        - Natural radio/podcast language, concise, no unnecessary jargon.
        - Do not use long direct quotes. Rewrite the factual content in your own words.

        VERY IMPORTANT: Output must be between 2,000 and 2,400 words.
        Count your words and, if under target, keep expanding before ending.
      SYS
    end

    def build_prompt(items, edition:)
      lines = []
      lines << "Write the script for the Robotcast podcast IN ENGLISH, following the rules above."
      lines << "Theme: today’s technology news."
      lines << "Important: for each story, do not compress multiple bullets into the same line."
      lines << "Cover ALL the news items and ALL the bullets below."
      lines << ""
      lines << "Bullets + Sources (YOU MAY ONLY USE WHAT IS BELOW. Do not add, invent, or change. Each bullet must appear in at least one line):"

      items.each_with_index do |it, idx|
        title   = it.respond_to?(:section_title) ? it.section_title : it[:section_title]
        url     = it.respond_to?(:url)           ? it.url           : it[:url]
        bullets = it.respond_to?(:bullets)       ? Array(it.bullets) : Array(it[:bullets])
        excerpt = source_excerpt_for(it)

        lines << ""
        lines << "Story #{idx + 1}: #{title}"
        bullets.each { |b| lines << " - #{b}" }
        lines << "Source (URL): #{url}" if url
        if excerpt && !excerpt.empty?
          lines << "Source excerpts (optional; use if helpful):"
          lines << excerpt
        end
      end

      if edition
        lines << ""
        lines << "Edition metadata:"
        lines << "- edition_url: #{edition.respond_to?(:edition_url) ? edition.edition_url : edition[:edition_url]}"
        lines << "- published_at: #{edition.respond_to?(:published_at) ? edition.published_at : edition[:published_at]}"
      end

      lines << ""
      lines << "If you need additional context from any of the URLs above, call the web_search tool, restricted to the allowed domains. Use only the information returned by the tool (rewritten in your own words)."
      lines << ""
      lines << "Expected format (use the labels exactly as shown):"
      lines << "Title: <single line>"
      lines << "Summary: <short paragraph>"
      lines << "Greeting:"
      lines << "Ada: ..."
      lines << "Body:"
      lines << "Ada: ..."
      lines << "Alan: ..."
      lines << "..."
      lines << "Closing:"
      lines << "Ada: ..."
      lines.join("\n")
    end

    def order_items(items)
      arr = items.is_a?(ActiveRecord::Relation) ? items.to_a : items
      arr.sort_by do |it|
        pos = it.respond_to?(:section_position) ? it.section_position : it.dig(:extra, :section_position) || 9999
        pos.to_i
      end
    end

    def extract_output_text(response)
      if response.respond_to?(:output)
        chunks = response.output.flat_map { |o|
          if o.respond_to?(:content)
            Array(o.content)
          else
            Array(o[:content]) rescue []
          end
        }
        texts = chunks.map { |c|
          if c.respond_to?(:text)
            c.text
          else
            c[:text] rescue nil
          end
        }.compact
        return texts.join("\n").strip unless texts.empty?
      end

      json = response.respond_to?(:to_h) ? response.to_h : response
      (json.dig(:output)&.flat_map { |o| Array(o[:content]) }&.map { |c| c[:text] }&.compact&.join("\n") || json.to_s).strip
    end

    # Extrai SOMENTE falas do corpo principal (ignora Greeting/Closing)
    # Ignora até 2 falas logo após "Greeting:" (intro), mesmo que "Body:" não apareça.
    def extract_dialog_lines(script_text)
      dialog = []
      mode = :body
      greeting_skip = 0

      script_text.each_line do |raw|
        line = raw.strip
        next if line.empty?

        if line.match?(/\Agreeting\b\s*:?\s*\z/i)
          mode = :greeting
          greeting_skip = 0
          next
        elsif line.match?(/\Abody\b\s*:?\s*\z/i)
          mode = :body
          next
        elsif line.match?(/\Aclosing\b\s*:?\s*\z/i)
          mode = :closing
          next
        end

        is_ada  = line.start_with?("Ada:")
        is_alan = line.start_with?("Alan:")
        next unless is_ada || is_alan

        speaker = is_ada ? "Ada" : "Alan"
        text = line.sub(/^Ada:\s*/i, "")
        text = text.sub(/^Alan:\s*/i, "")
        text = guard_words(text.to_s.strip)
        next if text.empty?

        case mode
        when :greeting
          if greeting_skip < 2
            greeting_skip += 1
            next
          else
            mode = :body
          end
        when :closing
          next
        end

        dialog << { speaker: speaker, text: text }
      end

      dialog
    end

    # Converte um bloco (após "Greeting:") em dialog [{speaker:"Ada", text:"..."}]
    def parse_ada_block_to_dialog(block_text)
      out = []
      block_text.to_s.each_line do |raw|
        line = raw.strip
        next if line.empty?
        next unless line.start_with?("Ada:")
        text = line.sub(/^Ada:\s*/i, "").strip
        text = guard_words(strip_links_for_speech(text))
        next if text.empty?
        out << { speaker: "Ada", text: text }
      end
      out
    end

    # Extrai o bloco “Greeting:” (apenas Ada) para usar como intro
    def extract_intro_block(script_text)
      lines = script_text.to_s.split("\n")
      i = lines.index { |l| l.strip.match?(/\Agreeting\b\s*:?\s*\z/i) }
      return "" unless i

      collected = []
      j = i + 1
      while j < lines.length && collected.length < 2
        t = lines[j].to_s.strip
        break if t.match?(/\Abody:\s*\z/i) || t.match?(/\Aclosing:\s*\z/i)
        collected << t if t.start_with?("Ada:")
        j += 1
      end
      collected.join("\n")
    end

    # Extrai o bloco "Closing:" até o fim (apenas Ada)
    def extract_finish_block(script_text)
      lines = script_text.to_s.split("\n")
      idx = lines.index { |l| l.strip.match?(/\Aclosing\b\s*:?\s*\z/i) }
      return "" unless idx

      closing_lines = lines[(idx + 1)..-1] || []
      closing_dialog = closing_lines.select { |l| l.strip.start_with?("Ada:") }
      closing_dialog.join("\n")
    end

    # Guard rail
    def guard_words(text)
      t = text.to_s.dup
      t.gsub!(/\bxai\b/i, "xAI")
      t
    end

    def strip_links_for_speech(text)
      t = text.to_s.dup
      t.gsub!(%r{https?://\S+}i, "")
      t.gsub!(/[🔗•]\s*/u, "")
      t.gsub!(/\s+/, " ")
      t.gsub!(/\s+([,.;:!?])/, '\1')
      t.strip
    end

    def truncated?(resp)
      if resp.respond_to?(:output)
        Array(resp.output).each do |o|
          fr = if o.respond_to?(:finish_reason)
                 o.finish_reason
               elsif o.respond_to?(:to_h)
                 (o.to_h[:finish_reason] rescue nil)
               end
          return true if fr.to_s == "length"
        end
      end
      h = resp.respond_to?(:to_h) ? resp.to_h : nil
      if h && h[:output].is_a?(Array)
        return h[:output].any? { |o| (o.is_a?(Hash) ? o[:finish_reason] : nil).to_s == "length" }
      end
      false
    end

    def incomplete_due_to_max_tokens?(resp)
      h = resp.respond_to?(:to_h) ? resp.to_h : nil
      return false unless h
      h[:status].to_s == "incomplete" &&
        (h[:incomplete_details].is_a?(Hash) ?
           h[:incomplete_details][:reason].to_s == "max_output_tokens" :
           false)
    end

    # --- helpers ---

    def source_excerpt_for(item, max_chars: 1400)
      raw = if item.respond_to?(:source_excerpt)
              item.source_excerpt
            else
              item[:source_excerpt]
            end
      return nil if raw.nil?
      s = raw.to_s.strip
      return nil if s.empty?
      s.length <= max_chars ? s : (s[0, max_chars - 1].rstrip + "…")
    end
  end
end
