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
    #       :source_excerpt (String, opcional) -> texto curto extraído da matéria
    # edition: Edition (opcional)
    #
    # return:
    # {
    #   edition_url:, published_at:,
    #   title:, caption:, intro:, finish:, script_text:,
    #   dialog: [ {speaker:"Eida", text:"..."}, {speaker:"Alan", text:"..."} ],
    #   raw:
    # }
    def call(items:, edition: nil)
      raise ArgumentError, "items must not be empty" if items.blank?

      ordered = order_items(items) # usa TODOS os itens
      prompt  = build_prompt(ordered, edition:)

      # 1ª tentativa
      response = @client.responses.create(
        model: @model,  # use um modelo que suporte web_search_preview (ex.: "gpt-4.1-2025-04-14")
        input: [
          { role: "system", content: system_instructions_ptbr },
          { role: "user",   content: prompt }
        ],
        tools: [
          { type: "web_search_preview" } # ← sem domains, id, description, etc.
        ],
        tool_choice: "auto",
        include: ["web_search_call.action.sources"],  # opcional: retorna fontes usadas
        max_output_tokens: 10000,
      )

      puts "##########################"
      puts response
      puts "##########################"

      # Retry se incompleto por limite de tokens
      if incomplete_due_to_max_tokens?(response) || truncated?(response)
        response = @client.responses.create(
          model: @model,
          input: [
            { role: "system", content: system_instructions_ptbr },
            { role: "user",   content: prompt }
          ],
          max_output_tokens: 14000,
          reasoning: { effort: "low" }
        )
      end

      script_text = extract_output_text(response).to_s.strip

      title   = script_text[/^t[ií]tulo\s*:\s*(.+)$/i, 1] ||
                script_text[/^#\s*(.+)$/, 1] ||
                "Robotcast"

      # Base do caption = resumo (sem links ainda)
      summary = script_text[/^resumo\s*:\s*(.+)$/i, 1].to_s.strip

      # Monta caption com links (para postar)
      caption = summary.dup
      if edition && edition.respond_to?(:items)
        urls = edition.items.order(:section_position).pluck(:url).compact.uniq
        links_text = urls.map { |u| "🔗 #{u}" }.join(" ")
        caption = [caption, links_text].reject(&:blank?).join(" ")
      end

      # --- Blocos especiais ---
      # Saudação (somente Eida)
      intro_block = extract_intro_block(script_text)
      intro_text  = guard_words(strip_links_for_speech(intro_block))
      intro       = intro_text

      # Encerramento (somente Eida)
      finish_block = extract_finish_block(script_text)
      finish_text  = guard_words(strip_links_for_speech(finish_block))
      finish       = finish_text

      # --- Dialog principal do corpo ---
      body_dialog = extract_dialog_lines(script_text) # Eida/Alan (corpo)

      # --- Converte Saudação/Encerramento em dialog (Eida) e monta roteiro completo ---
      intro_dialog  = parse_eida_block_to_dialog(intro_block)
      finish_dialog = parse_eida_block_to_dialog(finish_block)
      full_dialog   = intro_dialog + body_dialog + finish_dialog

      {
        edition_url:  edition.respond_to?(:edition_url) ? edition.edition_url : edition&.dig(:edition_url),
        published_at: edition.respond_to?(:published_at) ? edition.published_at : edition&.dig(:published_at),
        title:        title.strip,
        caption:      caption.strip,   # COM URLs
        intro:        intro.strip,     # SEM URLs (saudação, Eida)
        finish:       finish.strip,    # SEM URLs (encerramento, Eida)
        script_text:  script_text,
        dialog:       full_dialog,     # <-- já inclui intro(Eida) + corpo + finish(Eida)
        raw:          response
      }
    end

    private

    def system_instructions_ptbr
      <<~SYS
        Você é roteirista do podcast "Robotcast" em português do Brasil que lança episódios diariamente.

        Objetivo:
        - Capturar o ouvinte já na introdução com um gancho forte (pergunta, dado curioso ou cena narrada).
        - Cobrir TODAS as notícias e TODOS os bullets fornecidos (sem pular tópicos).
        - Duração alvo: 2.000–2.400 palavras (NÃO MENOS QUE 1.900), com ritmo natural de rádio/podcast.
        - Duas vozes:
          * Eida: casual, clara e confiante (sem formalidade excessiva).
          * Alan: casual com humor leve (sutil, nada exagerado).
        - Finalizar com um resumo inspirador e um CTA (ex: “siga o podcast”, “compartilhe com amigos”).

        Estrutura obrigatória:
          1) "Título:" — linha única com o título do episódio.
          2) "Resumo:" — um parágrafo curto (sem links).
          3) "Saudação:" — 1 fala, APENAS "Eida:" (sem links), com apresentação dos apresentadores, saudação aos ouvintes e teaser do episódio.
          4) Corpo — todo o restante em falas "Eida:" ou "Alan:", uma fala por linha.
          5) "Encerramento:" — 1 a 2 falas, APENAS "Eida:", com agradecimento/CTA (sem links).

        Regras de factualidade (OBRIGATÓRIO):
        - Você SÓ pode usar:
          (a) o texto dos BULLETS que eu fornecer e
          (b) trechos copiados das fontes (se eu também fornecer esses trechos no prompt) OU trechos retornados por uma chamada à ferramenta de busca web_search.
        - Se precisar de contexto da URL, CHAME a ferramenta web_search. Restrinja-se aos domínios permitidos enviados. Não use outros sites.
        - Use SOMENTE informação que esteja nos bullets, nos trechos incluídos no prompt ou nos trechos que você MESMO recuperar via web_search. Não extrapole.
        - NÃO invente, NÃO suponha, NÃO altere nomes, números ou condições.
        - NÃO use qualificadores não previstos nos bullets/trechos, como: “suposto”, “parece”, “talvez”, “provável”, “rumores” etc.
        - Não cite fontes nominalmente no texto (o app cuidará dos links no caption). Não inclua URLs no roteiro.

        Marcação obrigatória:
        - TODAS as palavras, nomes próprios, siglas e marcas em inglês DEVEM ser envolvidas por [[en]] e [[/en]].
          Exemplo: [[en]]OpenAI[[/en]], [[en]]Apple Watch[[/en]], [[en]]Microsoft Teams[[/en]], [[en]]Robotcast[[/en]], [[en]]xAI[[/en]].
        - Robotcast e xAI devem ser consideradas palavras em inglês.

        Formatação:
        - Após o "Resumo:", não escreva linhas sem "Eida:" ou "Alan:" no início, exceto os marcadores literais "Saudação:" e "Encerramento:".
        - Cada bullet deve ser transformado em PELO MENOS três falas.
        - Cada bullet deve ser tratado separadamente, sem misturar conteúdos de bullets diferentes na mesma fala.
        - Cada bullet deve ter uma introdução curta (1 frase) antes de apresentar a informação principal, para dar contexto ao ouvinte.
        - Produza no mínimo 6–8 falas por notícia e 2–3 falas de transição entre as notícias.

        Estilo:
        - Linguagem natural de rádio/podcast, concisa, sem jargão desnecessário.
        - Não faça citações longas. Reescreva em suas palavras o conteúdo factual coletado.
      SYS
    end

    def build_prompt(items, edition:)
      lines = []
      lines << "Escreva o roteiro do podcast Robotcast EM PORTUGUÊS DO BRASIL, seguindo as regras acima."
      lines << "Tema: notícias de tecnologia do dia."
      lines << "Importante: para cada notícia, não compacte múltiplos bullets na mesma fala."
      lines << "Cobrir TODAS as notícias e TODOS os bullets a seguir."
      lines << ""
      lines << "Bullets + Fontes (VOCÊ SÓ PODE USAR O QUE ESTÁ ABAIXO. Não adicione, não invente, não altere. Cada bullet deve aparecer em pelo menos uma fala):"

      items.each_with_index do |it, idx|
        title   = it.respond_to?(:section_title) ? it.section_title : it[:section_title]
        url     = it.respond_to?(:url)           ? it.url           : it[:url]
        bullets = it.respond_to?(:bullets)       ? Array(it.bullets) : Array(it[:bullets])
        excerpt = source_excerpt_for(it) # opcional: pequeno trecho da matéria já extraído por você

        lines << ""
        lines << "Notícia #{idx + 1}: #{title}"
        bullets.each { |b| lines << " - #{b}" }
        lines << "Fonte (URL): #{url}" if url
        if excerpt && !excerpt.empty?
          lines << "Trechos da fonte (opcional; use se forem úteis):"
          lines << excerpt
        end
      end

      if edition
        lines << ""
        lines << "Metadados da edição:"
        lines << "- edition_url: #{edition.respond_to?(:edition_url) ? edition.edition_url : edition[:edition_url]}"
        lines << "- published_at: #{edition.respond_to?(:published_at) ? edition.published_at : edition[:published_at]}"
      end

      lines << ""
      lines << "Se precisar de contexto adicional de alguma URL acima, chame a ferramenta web_search, restringindo-se aos domínios permitidos. Use apenas as informações retornadas pela ferramenta (reescritas com suas palavras)."
      lines << ""
      lines << "Formato esperado (respeite os rótulos exatamente):"
      lines << "Título: <linha única>"
      lines << "Resumo: <parágrafo curto>"
      lines << "Saudação:"
      lines << "Eida: ..."
      lines << "Corpo:"
      lines << "Eida: ..."
      lines << "Alan: ..."
      lines << "..."
      lines << "Encerramento:"
      lines << "Eida: ..."
      lines.join("\n")
    end

    # Permite usar ActiveRecord ou Hash
    def order_items(items)
      arr = items.is_a?(ActiveRecord::Relation) ? items.to_a : items
      arr.sort_by do |it|
        pos = it.respond_to?(:section_position) ? it.section_position : it.dig(:extra, :section_position) || 9999
        pos.to_i
      end
    end

    # Concatena o texto retornado pela Responses API (robusto para SDKs diferentes)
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

    # Extrai SOMENTE falas do corpo principal (ignora “Saudação:” e “Encerramento:”)
    # Ignora até 2 falas logo após "Saudação:" (intro), mesmo que "Corpo:" não apareça.
    # Ignora todo o bloco após "Encerramento:".
    def extract_dialog_lines(script_text)
      dialog = []
      mode = :body            # :greeting, :body, :closing
      greeting_skip = 0       # quantas falas já ignoramos na saudação (máx 2)

      script_text.each_line do |raw|
        line = raw.strip
        next if line.empty?

        if line.match?(/\Asaudação\b\s*:?\s*\z/i)
          mode = :greeting
          greeting_skip = 0
          next
        elsif line.match?(/\Acorpo\b\s*:?\s*\z/i)
          mode = :body
          next
        elsif line.match?(/\Aencerramento\b\s*:?\s*\z/i)
          mode = :closing
          next
        end

        is_eida  = line.start_with?("Eida:")
        is_turin = line.start_with?("Alan:") || line.start_with?("Turin:")
        next unless is_eida || is_turin

        speaker = is_eida ? "Eida" : "Alan"
        text = line.sub(/^Eida:\s*/i, "")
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

    # Converte um bloco de falas para dialog [{speaker:"Eida", text: "..."}]
    # Mantém "somente Eida" — qualquer "Alan:" é ignorado.
    def parse_eida_block_to_dialog(block_text)
      out = []
      block_text.to_s.each_line do |raw|
        line = raw.strip
        next if line.empty?
        next unless line.start_with?("Eida:")
        text = line.sub(/^Eida:\s*/i, "").strip
        text = guard_words(strip_links_for_speech(text))
        next if text.empty?
        out << { speaker: "Eida", text: text }
      end
      out
    end

    # Extrai o bloco “Saudação:” (apenas falas Eida) para usar como intro
    def extract_intro_block(script_text)
      lines = script_text.to_s.split("\n")
      i = lines.index { |l| l.strip.match?(/\Asaudação\b\s*:?\s*\z/i) }
      return "" unless i

      collected = []
      j = i + 1
      while j < lines.length && collected.length < 2
        t = lines[j].to_s.strip
        break if t.match?(/\Acorpo:\s*\z/i) || t.match?(/\Aencerramento:\s*\z/i)
        collected << t if t.start_with?("Eida:")
        j += 1
      end
      collected.join("\n")
    end

    # Extrai o bloco "Encerramento:" até o fim (apenas Eida)
    def extract_finish_block(script_text)
      lines = script_text.to_s.split("\n")
      idx = lines.index { |l| l.strip.match?(/\Aencerramento\b\s*:?\s*\z/i) }
      return "" unless idx

      closing_lines = lines[(idx + 1)..-1] || []
      closing_dialog = closing_lines.select { |l| l.strip.start_with?("Eida:") }
      closing_dialog.join("\n")
    end

    # Guard rail: toda ocorrência de "OpenAI" vira "Open AI"
    def guard_words(text)
      text.to_s.dup
    end

    # Remove URLs e marcadores — útil para fala/intro/finish
    def strip_links_for_speech(text)
      t = text.to_s.dup
      t.gsub!(%r{https?://\S+}i, "")   # remove URLs
      t.gsub!(/[🔗•]\s*/u, "")         # remove marcadores
      t.gsub!(/\s+/, " ")              # normaliza espaços
      t.gsub!(/\s+([,.;:!?])/, '\1')   # tira espaço antes de pontuação
      t.strip
    end

    # Detecta truncamento por comprimento via finish_reason == "length"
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

    # Detecta status incompleto por max_output_tokens
    def incomplete_due_to_max_tokens?(resp)
      h = resp.respond_to?(:to_h) ? resp.to_h : nil
      return false unless h
      h[:status].to_s == "incomplete" &&
        (h[:incomplete_details].is_a?(Hash) ?
           h[:incomplete_details][:reason].to_s == "max_output_tokens" :
           false)
    end

    # --- helpers ---

    # Busca excerpt opcional do item (String), com hard cap para não estourar tokens.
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
