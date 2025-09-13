# frozen_string_literal: true
require "feedjira"
require "httpx"
require "nokogiri"
require "uri"

module Clients
  class Techpresso
    RSS_URL  = "https://www.dupple.com/techpresso-archives/rss.xml"
    TIMEOUTS = { connect_timeout: 8, read_timeout: 12, write_timeout: 8 }.freeze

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

    # --- client básico com timeouts ---
    def httpx_client
      HTTPX.with(timeout: TIMEOUTS)
    end

    # --- GET com retries/backoff e tratamento de ErrorResponse ---
    def safe_get!(url, headers:)
      max_attempts = 3
      attempt = 0
      last_err = nil

      while attempt < max_attempts
        attempt += 1
        begin
          res = httpx_client.get(url, headers: headers)

          if res.is_a?(HTTPX::ErrorResponse)
            # Resposta de erro HTTPX (ex.: DNS, timeout, etc.)
            err = res.error
            raise "#{URI(url).host} GET error: #{err.class}: #{err.message}"
          end

          unless res.status == 200
            raise "GET #{url} returned #{res.status}"
          end

          return res.to_s
        rescue HTTPX::Error => e
          last_err = e
          sleep(0.5 * attempt) if attempt < max_attempts
          next
        rescue => e
          last_err = e
          sleep(0.5 * attempt) if attempt < max_attempts
          next
        end
      end

      raise(last_err || "GET #{url} failed after #{max_attempts} attempts")
    end

    def latest_edition_entry!
      body = safe_get!(RSS_URL, headers: headers)
      feed = Feedjira.parse(body)
      entry = feed.entries.first or raise "RSS vazio"
      {
        title:        entry.title&.strip,
        url:          entry.url || entry.entry_id&.to_s || raise("RSS entry sem URL/ID"),
        published_at: (entry.published || Time.now.utc)
      }
    end

    def get_html!(url)
      safe_get!(url, headers: headers)
    end

    def headers
      {
        "User-Agent" => "RailsTechPodcastBot/1.0 (+https://example.com)",
        "Accept"     => "text/html,application/rss+xml,application/xml;q=0.9,*/*;q=0.8"
      }
    end

    # --- parser: H2 + LIs diretos (ignora UL, P etc.) ---
    def parse_h2_with_direct_lis(html, edition_url:, published_at:)
      doc  = Nokogiri::HTML(html)
      root = doc.at_css("article, main, .content, .post-content, .entry-content") || doc

      sections_by_url = {}
      section_order   = 0

      root.css("h2").each do |h2|
        section_title = extract_h2_title_text(h2)
        raw_link      = h2.at_css("a[href]")&.[]("href")
        absolute_url  = absolutize_href(raw_link, edition_url)
        next unless absolute_url

        section_order += 1
        bullets = []

        # Varre irmãos diretos até o próximo H2/H3 — pega somente <li>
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

        key   = normalize_url(absolute_url)
        entry = sections_by_url[key]

        if entry
          entry[:bullets] |= bullets
          entry[:extra][:section_position] = [entry[:extra][:section_position], section_order].min
        else
          sections_by_url[key] = {
            source:        "techpresso",
            section_title: section_title,
            url:           absolute_url,  # único campo de link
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

      sections_by_url.values.sort_by { |h| h[:extra][:section_position] }
    end

    # Remove querys de tracking e normaliza host/esquema/fragment
    def normalize_url(u)
      uri = URI.parse(u) rescue nil
      return u unless uri
      uri.host     = uri.host&.downcase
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
