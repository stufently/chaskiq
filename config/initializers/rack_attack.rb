# frozen_string_literal: true

if Rails.env.production? || Rails.env.staging?
  redis_url = Chaskiq::Config.get("REDIS_URL")
  if redis_url.present?
    Rack::Attack.cache.store = ActiveSupport::Cache::RedisCacheStore.new(url: redis_url)
  else
    Rails.logger.warn("Rack::Attack uses Rails.cache because REDIS_URL is empty")
  end
end

Rack::Attack.throttle("logins/ip", limit: 20, period: 1.hour) do |req|
  next unless req.post? && %r{\A/+oauth/+token(?:\.[^/.?]+)?/*\z}.match?(req.path)

  grant_type = begin
    body_params = if req.media_type == "application/json"
                    JSON.parse(ActionDispatch::Request.new(req.env).raw_post)
                  else
                    req.POST
                  end
    req.GET.fetch("grant_type") { body_params["grant_type"] if body_params.is_a?(Hash) }
  rescue StandardError
    # Invalid parameters must still consume an attempt.
    nil
  end
  (req.ip || req.env["REMOTE_ADDR"] || "unknown") unless grant_type == "refresh_token"
end

# Every request to these endpoints can create a blob record anonymously:
# the messenger uploader, Active Storage's own route (default routes_prefix)
# and the createDirectUpload/createUrlUpload GraphQL mutations. They share
# one counter. Paths are matched on PATH_INFO, as Rails routes them.
module DirectUploadThrottle
  UPLOAD_PATH = %r{\A/+(?:api/+v1|rails/+active_storage)/+direct_uploads(?:\.[^/.?]+)?/*\z}
  GRAPHQL_PATH = %r{\A/+(?:api/+)?graphql(?:\.[^/.?]+)?/*\z}

  module_function

  def match?(req)
    return false unless req.post?

    UPLOAD_PATH.match?(req.path_info) || (GRAPHQL_PATH.match?(req.path_info) && mutation?(req))
  end

  # Parses the body with the controller's own parsers (cached in the env), so
  # both see the same query. A body Rails cannot parse never reaches a resolver.
  def mutation?(req)
    request = ActionDispatch::Request.new(req.env)
    [request.query_parameters["query"], request.request_parameters["query"]].any? do |query|
      query = query.to_s
      query.include?("createDirectUpload") || query.include?("createUrlUpload")
    end
  rescue StandardError
    false
  end
end

Rack::Attack.throttle("direct_uploads/ip", limit: 30, period: 10.minutes) do |req|
  next unless DirectUploadThrottle.match?(req)

  req.ip || req.env["REMOTE_ADDR"] || "unknown"
end

ActiveSupport::Notifications.subscribe("rack.attack") do |_name, _start, _finish, _request_id, payload|
  match_type = payload.is_a?(Hash) ? payload[:request]&.env&.dig("rack.attack.match_discriminator") : nil
  Rails.logger.info("Rack::Attack throttled #{match_type}") if match_type
end
