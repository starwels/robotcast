xml.instruct! :xml, version: "1.0", encoding: "UTF-8"

xml.rss version: "2.0", "xmlns:itunes" => "http://www.itunes.com/dtds/podcast-1.0.dtd" do
xml.channel do
xml.title       @podcast_title
xml.description @podcast_description
xml.link        @podcast_site
xml.language    @language
xml.lastBuildDate @episodes.first&.published_at&.rfc2822

# iTunes/Spotify required metadata
xml.itunes :author, @author
xml.itunes :summary, @podcast_description
xml.itunes :explicit, @explicit ? "yes" : "no"
xml.itunes :owner do
xml.itunes :name,  @podcast_owner_name
xml.itunes :email, @podcast_owner_email
end
xml.itunes :image, href: @podcast_image_url
xml.itunes :category, text: @category

@episodes.each do |ep|
xml.item do
xml.title       ep.title
xml.description ep.description
xml.pubDate     ep.published_at.rfc2822
xml.guid        ep.id
xml.link        episode_url(ep)

# Enclosure (arquivo de áudio)
xml.enclosure(
url:  rails_blob_url(ep.audio, host: Rails.application.routes.default_url_options[:host]),
length: ep.audio.blob.byte_size,
type: ep.audio.blob.content_type
)

xml.itunes :author, @author
xml.itunes :explicit, @explicit ? "yes" : "no"
xml.itunes :duration, ep.duration if ep.respond_to?(:duration)
end
end
end
end
