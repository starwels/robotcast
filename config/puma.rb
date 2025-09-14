# config/puma.rb

max_threads = Integer(ENV.fetch("RAILS_MAX_THREADS", 3))
min_threads = Integer(ENV.fetch("RAILS_MIN_THREADS", max_threads))
threads min_threads, max_threads

environment ENV.fetch("RAILS_ENV", "production")

# Cloud Run sets PORT=8080. Make Puma listen there.
port Integer(ENV.fetch("PORT", 8080))  # binds to 0.0.0.0 by default

# No workers by default (single mode). Cluster-only hooks disabled.
workers Integer(ENV.fetch("WEB_CONCURRENCY", 0))
preload_app! if ENV["WEB_CONCURRENCY"].to_i > 0

# Only define before_worker_boot in cluster mode
if ENV["WEB_CONCURRENCY"].to_i > 0
  before_worker_boot do
    begin
      require "active_record"
      ActiveRecord::Base.establish_connection if defined?(ActiveRecord::Base)
    rescue LoadError
    end
  end
end

plugin :tmp_restart
plugin :solid_queue if ENV["SOLID_QUEUE_IN_PUMA"]
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]
