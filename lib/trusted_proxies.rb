# frozen_string_literal: true

require "ipaddr"

# Which peers may set the client address through X-Forwarded-For, for both
# Rack's request.ip (Rack::Attack throttles) and Rails' request.remote_ip
# (audit logs). Configured by the TRUSTED_PROXIES environment variable:
#
#   unset or empty  Rack/Rails defaults: loopback and private ranges
#                   (10/8, 172.16/12, 192.168/16, fc00::/7; Rails also
#                   169.254/16 and fe80::/10)
#   none            nobody: the client address is always REMOTE_ADDR
#   list            only these IPs/CIDRs, comma or space separated, replacing
#                   the defaults (add 127.0.0.1 yourself for a local proxy)
module TrustedProxies
  class InvalidConfig < ArgumentError; end

  # Matches a String address against the configured networks; used as the
  # single element of config.action_dispatch.trusted_proxies (Rails compares
  # each proxy with ===).
  class Matcher
    def initialize(networks)
      @networks = networks.freeze
    end

    def trusted?(address)
      ip = TrustedProxies.parse_address(address)
      return false unless ip

      @networks.any? { |network| network.family == ip.family && network.include?(ip) }
    end
    alias === trusted?
  end

  module_function

  # Returns nil for the defaults, or a Matcher.
  def parse(value)
    entries = value.to_s.split(/[\s,]+/).reject(&:empty?)
    return nil if entries.empty?
    return Matcher.new([]) if entries.map(&:downcase) == ["none"]

    networks = entries.map do |entry|
      network = IPAddr.new(entry)
      network.ipv6? && network.ipv4_mapped? ? network.native : network
    rescue ArgumentError
      raise InvalidConfig, "TRUSTED_PROXIES: #{entry.inspect} is not an IP address or CIDR " \
                           "(use a comma-separated list, or \"none\")"
    end
    Matcher.new(networks)
  end

  def parse_address(address)
    ip = IPAddr.new(address.to_s)
    ip = ip.native if ip.ipv6? && ip.ipv4_mapped?
    ip
  rescue ArgumentError
    nil
  end

  # Applies the setting to Rack and returns the value for
  # config.action_dispatch.trusted_proxies (nil keeps Rails' defaults).
  def configure(value)
    matcher = parse(value)
    Rack::Request.ip_filter = ->(ip) { matcher.trusted?(ip) } if matcher
    matcher && [matcher]
  end

  # Rails takes the client address from X-Forwarded-For even when the peer
  # (REMOTE_ADDR) is not a trusted proxy. Rack does not: a request that comes
  # straight from an untrusted address is that address. Do the same in Rails.
  module DirectPeer
    def calculate_ip
      remote_addr = sanitize_ips(ips_from(@req.remote_addr)).last
      return remote_addr if remote_addr && !filter_proxies([remote_addr]).empty?

      super
    end
  end
end

ActionDispatch::RemoteIp::GetIp.prepend(TrustedProxies::DirectPeer)
