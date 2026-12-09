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

# Agents' uploads through the agent endpoint (/graphql: the dashboard and the
# tour editor) are not counted, so agents behind one NAT do not get 429s. The
# check mirrors GraphqlController: a bearer token found in the database must be
# accessible and belong to an agent (a revoked or expired one is counted, as
# the controller refuses it); without such a token, the agent's Warden session
# from the signed and encrypted session cookie (which the controller accepts
# only with a CSRF token). Session cookies are not trusted on the anonymous
# upload paths, which have no CSRF check. Auth0 sign-ins are always counted.
module AgentUploadExemption
  AGENT_GRAPHQL_PATH = %r{\A/+graphql(?:\.[^/.?]+)?/*\z}

  module_function

  def agent?(req)
    return false unless AGENT_GRAPHQL_PATH.match?(req.path_info)
    return false if Chaskiq::Config.get("AUTH0_ENABLED") == "true"

    access_token = bearer_token(req)
    return agent_token?(access_token) if access_token

    session_agent?(req)
  rescue StandardError
    false
  end

  def bearer_token(req)
    request = ActionDispatch::Request.new(req.env)
    token = Doorkeeper::OAuth::Token.from_request(request, *Doorkeeper.config.access_token_methods)
    Doorkeeper.config.access_token_model.by_token(token) if token.present?
  end

  def agent_token?(access_token)
    access_token.accessible? && access_token.resource_owner_id.present? &&
      Agent.exists?(id: access_token.resource_owner_id)
  end

  # Devise hooks may log out (throw :warden) a session they refuse.
  def session_agent?(req)
    warden = req.env["warden"]
    return false unless warden

    result = false
    catch(:warden) { result = warden.authenticated?(:agent) }
    result == true
  end
end

Rack::Attack.throttle("direct_uploads/ip", limit: 30, period: 10.minutes) do |req|
  next unless DirectUploadThrottle.match?(req)
  next if AgentUploadExemption.agent?(req)

  req.ip || req.env["REMOTE_ADDR"] || "unknown"
end

ActiveSupport::Notifications.subscribe("rack.attack") do |_name, _start, _finish, _request_id, payload|
  match_type = payload.is_a?(Hash) ? payload[:request]&.env&.dig("rack.attack.match_discriminator") : nil
  Rails.logger.info("Rack::Attack throttled #{match_type}") if match_type
end
