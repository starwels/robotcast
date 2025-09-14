# syntax=docker/dockerfile:1
# check=error=true

###
# Production Dockerfile for Cloud Run
# - Multi-stage build to keep image slim
# - Includes FFmpeg (for your audio pipeline)
# - Precompiles assets without needing the master key at build time
# - Puma binds to $PORT (Cloud Run provides 8080)
###

ARG RUBY_VERSION=3.4.5
FROM docker.io/library/ruby:${RUBY_VERSION}-slim AS base

# Rails app lives here
WORKDIR /rails

# OS/runtime deps:
# - ffmpeg for audio processing
# - libvips for ActiveStorage variants
# - postgresql-client for db tasks
# - shared-mime-info for correct Content-Type
# - curl for health/debug
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      ffmpeg \
      libvips \
      postgresql-client \
      shared-mime-info \
      curl && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives

# Set production environment defaults
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development test" \
    RAILS_LOG_TO_STDOUT="1" \
    RAILS_SERVE_STATIC_FILES="true" \
    PORT="8080"

# -------------------
# Build stage
# -------------------
FROM base AS build

# Build deps for native gems + JS
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      build-essential \
      git \
      libpq-dev \
      libyaml-dev \
      pkg-config \
      nodejs \
      npm && \
    npm install -g yarn && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives

# Install gems
COPY Gemfile Gemfile.lock ./
RUN bundle install --jobs 4 --retry 3 && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

# JS deps (if present)
COPY package.json yarn.lock* ./
RUN if [ -f package.json ]; then yarn install --frozen-lockfile || true; fi

# App code
COPY . .

# Precompile bootsnap for app code
RUN bundle exec bootsnap precompile app/ lib/

# Precompile assets without requiring real master key
# (SECRET_KEY_BASE_DUMMY is enough for asset compilation)
ENV SECRET_KEY_BASE_DUMMY=1
RUN ./bin/rails assets:precompile

# -------------------
# Final runtime image
# -------------------
FROM base

# Copy bundles and app
COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build /rails /rails

# Create non-root user
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    chown -R rails:rails /rails
USER 1000:1000

# Expose Cloud Run port
EXPOSE 8080

# Start the web server. Bind explicitly to 0.0.0.0 and use the Cloud Run port.
CMD ["bash", "-lc", "bundle exec puma -C config/puma.rb -b tcp://0.0.0.0:${PORT:-8080}"]
