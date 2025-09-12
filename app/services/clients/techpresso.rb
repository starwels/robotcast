# frozen_string_literal: true
require "feedjira"
require "httpx"
require "nokogiri"
require "uri"

module Clients
  class Techpresso
    RSS_URL  = "https://www.dupple.com/techpresso-archives/rss.xml"
    TIMEOUTS = { connect_timeout: 5, read_timeout: 10, write_timeout: 5 }.freeze

    def call(limit: 10)
      edition = latest_edition_entry!
      html    = get_html!(edition[:url])

      sections = parse_h2_with_direct_lis(
        html,
        edition_url: edition[:url],
        published_at: edition[:published_at]
      ).first(limit)
      
      {
        edition_url:  edition[:url],
        published_at: edition[:published_at],
        items:        sections
      }
    rescue => e
      Rails.logger.error("[Techpresso] #{e.class}: #{e.message}")
      { edition_url: nil, published_at: nil, items: [] }
    end

    private

    def latest_edition_entry!
      res = HTTPX.with(timeout: TIMEOUTS).get(RSS_URL, headers: headers)
      raise "RSS GET #{res.status}" unless res.status == 200
      feed = Feedjira.parse(res.to_s)
      entry = feed.entries.first or raise "RSS vazio"
      {
        title: entry.title&.strip,
        url: entry.url || entry.entry_id&.to_s || raise("RSS entry sem URL/ID"),
        published_at: (entry.published || Time.now.utc)
      }
    end

    def get_html!(url)
      res = HTTPX.with(timeout: TIMEOUTS).get(url, headers: headers)
      raise "Edition GET #{res.status} url=#{url}" unless res.status == 200
      res.to_s
    end

    def headers
      { "User-Agent" => "RailsTechPodcastBot/1.0 (+https://example.com)" }
    end

    # --- new parser ---
    def parse_h2_with_direct_lis(html, edition_url:, published_at:)
      doc   = Nokogiri::HTML(html)
      root  = doc.at_css("article, main, .content, .post-content, .entry-content") || doc

      # usamos um hash por URL normalizada para juntar bullets da mesma notícia
      sections_by_url = {}
      section_order   = 0

      root.css("h2").each do |h2|
        section_title = extract_h2_title_text(h2)
        raw_link      = h2.at_css("a[href]")&.[]("href")
        section_link  = absolutize_href(raw_link, edition_url)
        next unless section_link # sem link no H2, pula

        section_order += 1
        bullets = []

        # varre irmãos diretos até o próximo h2/h3 — pega só <li>
        n = h2.next_sibling
        while n
          break if n.element? && n.name =~ /^h[23]$/i
          if n.element? && n.name == "li"
            text = n.text.to_s.strip
            bullets << text unless text.empty?
          end
          n = n.next_sibling
        end

        next if bullets.empty?

        key = normalize_url(section_link)
        entry = sections_by_url[key]

        if entry
          # mescla bullets sem duplicar
          entry[:bullets] |= bullets
          # mantém a menor posição (primeira aparição)
          entry[:extra][:section_position] = [entry[:extra][:section_position], section_order].min
        else
          sections_by_url[key] = {
            source:        "techpresso",
            section_title: section_title,
            section_link:  section_link,
            url:           section_link,       # alias
            bullets:       bullets.uniq,
            published_at:  published_at,
            extra: {
              edition_url:      edition_url,
              section_position: section_order,
              bullets_count:    bullets.size
            }
          }
        end
      end

      # retorna ordenado pela posição em que a seção aparece na página
      sections_by_url.values.sort_by { |h| h[:extra][:section_position] }
    end

    # Remove querys de tracking e normaliza host/esquema/fragment
    def normalize_url(u)
      uri = URI.parse(u) rescue nil
      return u unless uri

      # normaliza host para minúsculas e remove fragmento
      uri.host = uri.host&.downcase
      uri.fragment = nil

      uri.to_s
    end

    def extract_h2_title_text(h2)
      clone = h2.dup
      clone.css("a").remove
      clone.text.to_s.gsub(/\s+/, " ").strip
    end

    def absolutize_href(href, base)
      return nil if href.nil? || href.strip.empty?
      URI.join(base, href).to_s rescue href
    end
  end
end

# Exemplo no console:
Clients::Techpresso.new.call(limit: 20)
