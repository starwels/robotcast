max_threads = Integer(ENV.fetch("RAILS_MAX_THREADS", 3))
min_threads = Integer(ENV.fetch("RAILS_MIN_THREADS", max_threads))
threads min_threads, max_threads

environment ENV.fetch("RAILS_ENV", "production")

# Cloud Run provides PORT=8080; bind to it (do NOT hardcode 3000).
bind "tcp://0.0.0.0:#{ENV.fetch('PORT', '8080')}"

# Optional: scale with multiple workers (0 or unset = single process)
workers Integer(ENV.fetch("WEB_CONCURRENCY", 0))
preload_app! if ENV["WEB_CONCURRENCY"].to_i > 0

# Solid Queue inside Puma if you want (single-server pattern)
plugin :solid_queue if ENV["SOLID_QUEUE_IN_PUMA"]

# Allow `bin/rails restart`
plugin :tmp_restart

# Optional: set PID file if provided
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]

# Reconnect resources in workers (handy if you add DB later)
on_worker_boot do
  # Example for ActiveRecord (won’t error if AR missing):
  begin
    require "active_record"
    ActiveRecord::Base.establish_connection if defined?(ActiveRecord::Base)
  rescue LoadError
  end
end
