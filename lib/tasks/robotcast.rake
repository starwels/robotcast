namespace :robotcast do
  desc "Build daily episode"
  task build: :environment do
    BuildEpisodeJob.perform_later
  end
end
