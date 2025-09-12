# frozen_string_literal: true

class SaveItem
  # Uso:
  # Techpresso::SaveItem.new.call(edition: edition, item_hash: item)
  def call(edition:, item_hash:)
    raise ArgumentError, "edition required" unless edition.is_a?(Edition)
    raise ArgumentError, "item_hash must be a Hash" unless item_hash.is_a?(Hash)
    
    raw_url      = item_hash[:url] || item_hash[:section_link]
    section_link = item_hash[:section_link] || raw_url
    raise ArgumentError, "item.url/section_link missing" if raw_url.blank? && section_link.blank?
    
    # Canonicamos para dedupe (mesmo sem coluna normalized_url)
    url_key = canonical_url(raw_url || section_link)
    
    # upsert pela chave correta
    rec = Item.find_or_initialize_by(edition_id: edition.id, url: url_key)
    
    bullets  = Array(item_hash[:bullets]).map { |b| b.to_s.strip }.reject(&:blank?)
    old_bul  = Array(rec.try(:bullets))
    merged   = (old_bul + bullets).uniq
    
    extra    = (rec.try(:extra) || {}).merge(item_hash[:extra] || {})
    position = extra[:section_position] || extra["section_position"] || 9999
    published= coerce_time(item_hash[:published_at] || edition.published_at)
    
    assign_if_exists(rec, {
      edition_id:       edition.id,
      section_title:    item_hash[:section_title],
      section_link:     section_link,
      url:              url_key,          # armazenamos a versão canônica
      section_position: position,
      bullets:          merged,
      extra:            extra,
      published_at:     published
    })
    
    rec.save! if rec.changed?
    rec
  end
  
  private
  
  # remove fragmento e parâmetros de tracking; normaliza host
  def canonical_url(u)
    uri = URI.parse(u) rescue nil
    return u if uri.nil?
    
    uri.fragment = nil
    uri.host = uri.host&.downcase
    if uri.query
      params = URI.decode_www_form(uri.query)
      params.reject! { |k, _| k =~ /\Autm_|^fbclid$|^gclid$|^mc_cid$|^mc_eid$/i }
      uri.query = params.empty? ? nil : URI.encode_www_form(params)
    end
    uri.to_s
  end
  
  def coerce_time(v)
    return v if v.is_a?(Time) || v.is_a?(ActiveSupport::TimeWithZone)
    return v.to_time if v.respond_to?(:to_time)
    Time.zone.parse(v.to_s)
  end
  
  def assign_if_exists(rec, attrs)
    attrs.each { |k, v| rec[k] = v if rec.has_attribute?(k) }
  end
end
