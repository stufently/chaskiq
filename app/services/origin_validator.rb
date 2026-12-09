# frozen_string_literal: true

class OriginValidator
  attr_accessor :app, :host

  def initialize(app:, host:)
    @app = app
    @host = host
  end

  class NonAcceptedOrigin < StandardError
    def message
      "not accepted origin, check your app's domain_url or the origin were your widget is installed"
    end
  end

  def valid?
    return true if @app.blank?
    return true if @app == "*"

    results = @app.delete(" ").split(",").map do |domain|
      validate_domain(domain)
    end
    raise NonAcceptedOrigin if results.none? { |r| r == true }

    true
  end
  alias is_valid? valid?

  # A missing or malformed Origin (or domain entry) never matches: only
  # absolute http(s) URIs with a host are compared.
  def validate_domain?(domain)
    env_site = http_site(host)
    app_site = http_site(domain)
    return false if env_site.nil? || app_site.nil?

    # for now we will check for domain
    app_site == env_site
  end
  alias validate_domain validate_domain?

  private

  def http_site(value)
    return nil if value.blank?

    uri = Addressable::URI.parse(value.to_s.strip)
    return nil unless %w[http https].include?(uri.normalized_scheme) && uri.host.present?

    uri.normalized_site
  rescue Addressable::URI::InvalidURIError, TypeError
    nil
  end
end
