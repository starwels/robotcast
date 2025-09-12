# frozen_string_literal: true

class SaveEdition
  def call(payload)
    edition_url  = payload.fetch(:edition_url)
    published_at = coerce_time(payload.fetch(:published_at))
    
    edition = Edition.find_or_initialize_by(edition_url: edition_url)
    assign_if_exists(edition, {
      edition_url:  edition_url,
      published_at: published_at,
      source:       "techpresso",
      fetched_at:   Time.current
    })
    edition.save! if edition.changed?
    edition
  end
  
  private
  
  def coerce_time(v)
    return v if v.is_a?(Time) || v.is_a?(ActiveSupport::TimeWithZone)
    return v.to_time if v.respond_to?(:to_time)
    Time.zone.parse(v.to_s)
  end
  
  def assign_if_exists(rec, attrs)
    attrs.each { |k, v| rec[k] = v if rec.has_attribute?(k) }
  end
end
