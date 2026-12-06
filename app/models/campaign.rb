# frozen_string_literal: true

require "link_renamer"
require "open-uri"

class Campaign < Message
  class PremailerFetchError < StandardError; end

  validates :from_name, presence: true # , unless: :step_1?
  validates :from_email, presence: true # , unless: :step_1?
  validates :subject, presence: true # , unless: :step_1?

  def config_fields
    [
      { name: "name", label: I18n.t("definitions.campaigns.campaign_name.label"),
        hint: I18n.t("definitions.campaigns.campaign_name.hint"), type: "string", grid: { xs: "w-full", sm: "w-full" } },
      { name: "fromName", label: I18n.t("definitions.campaigns.from_name.label"), type: "string", grid: { xs: "w-full", sm: "w-1/2" } },
      { name: "subject", label: I18n.t("definitions.campaigns.email_subject.label"),
        hint: I18n.t("definitions.campaigns.email_subject.hint"), type: "text", grid: { xs: "w-full", sm: "w-full" } },
      # { name: 'fromEmail', label: I18n.t('definitions.campaigns.from_email.label'), type: 'string', grid: { xs: 'w-full', sm: 'w-1/2' } },
      # { name: "replyEmail", label: I18n.t("definitions.campaigns.reply_email.label"), type: "string",
      #   grid: { xs: "w-full", sm: "w-1/2" } },
      { name: "description", type: "textarea", grid: { xs: "w-full", sm: "w-full" } },
      { name: "timezone", type: "timezone",
        options: ActiveSupport::TimeZone.all.map { |o| o.tzinfo.name },
        multiple: false,
        grid: { xs: "w-full", sm: "w-full" } },
      # {name: "settings", type: 'string'} ,
      { name: "scheduledAt", label: I18n.t("definitions.campaigns.scheduled_at.label"), type: "datetime",
        grid: { xs: "w-full", sm: "w-1/2" } },
      { name: "scheduledTo", label: I18n.t("definitions.campaigns.scheduled_to.label"), type: "datetime",
        grid: { xs: "w-full", sm: "w-1/2" } }
    ]
  end

  def colors
    {
      delivery: "#9ae6b4",
      send: "#faf089",
      click: "#d6bcfa",
      open: "#90cdf4",
      bounces: "#ccc"
    }
  end

  def stats_fields
    [
      add_stat_field(
        name: "DeliverRateCount", label: "DeliverRateCount",
        keys: [{ name: "send", color: colors[:send] }, { name: "delivery", color: colors[:delivery] }]
      ),
      add_stat_field(
        name: "BouncesRateCount", label: "BouncesRateCount",
        keys: [{ name: "send", color: colors[:send] }, { name: "bounces", color: colors[:bounces] }]
      ),
      add_stat_field(
        name: "DeliverRateCount", label: "DeliverRateCount",
        keys: [{ name: "delivery", color: colors[:delivery] }, { name: "open", color: colors[:open] }]
      ),
      add_stat_field(
        name: "ClickRateCount", label: "ClickRateCount",
        keys: [{ name: "open", color: colors[:open] }, { name: "click", color: colors[:click] }]
      )
    ]
  end

  def delivery_progress
    return 0 if metrics.deliveries.empty?

    subscriptions.availables.size.to_f / metrics.deliveries.size * 100.0
  end

  def subscriber_status_for(subscriber); end

  # A "delivering" campaign whose state has not changed for this long lost its
  # MailSenderJob (retries exhausted, queue flushed) and may be launched again.
  # Relaunching is safe: MailSenderJob skips recipients with a "send" metric and
  # SesSenderJob delivers at most once per campaign and recipient.
  STALE_DELIVERY_AFTER = 1.hour

  # Launches the mailing once. The state switch is a single conditional UPDATE,
  # so a repeated or concurrent launch of a campaign that was sent or is being
  # delivered (and not stale) finds no row to update and enqueues nothing.
  # If the job cannot be enqueued (e.g. Redis is down) the state is put back,
  # so the campaign can be launched again instead of hanging in "delivering".
  def send_newsletter
    previous_state = state
    previous_updated_at = updated_at
    launched_at = Time.current
    launched = self.class.where(id: id)
                   .where("state IS NULL OR (state <> 'sent' AND (state <> 'delivering' OR updated_at < ?))",
                          launched_at - STALE_DELIVERY_AFTER)
                   .update_all(state: "delivering", updated_at: launched_at)
    return if launched.zero?

    self[:state] = "delivering"
    clear_attribute_changes([:state])
    begin
      MailSenderJob.perform_later(self)
    rescue StandardError
      self.class.where(id: id, state: "delivering", updated_at: launched_at)
          .update_all(state: previous_state, updated_at: previous_updated_at)
      self[:state] = previous_state
      clear_attribute_changes([:state])
      raise
    end
  end

  def delivered_to?(app_user)
    metrics.exists?(action: "send", app_user_id: app_user.id)
  end

  def test_newsletter
    CampaignMailer.test(self).deliver_later
  end

  def clone_newsletter
    cloned_record = deep_clone # (:include => :subscribers)
    cloned_record.name = name + "-copy"
    cloned_record
  end

  def detect_changed_template
    copy_template if changes.include?("template_id")
  end

  # deliver email + create metric
  def push_notification(subscription)
    SesSenderJob.perform_later(self, subscription)
  end

  def prepare_mail_to(subscription)
    CampaignMailer.newsletter(self, subscription)
  end

  def copy_template
    self.html_content    = template.body
    self.html_serialized = template.body
    self.css = template.css
  end

  def mustache_template_for(subscriber, html: nil)
    # html = LinkRenamer.convert(premailer, link_prefix)
    subscriber_options = subscriber.attributes
                                   .merge(attributes_for_template(subscriber))
                                   .merge(subscriber.properties)

    compiled_premailer = (html || premailer).gsub("%7B%7B", "{{").gsub("%7D%7D", "}}")
    Mustache.render(compiled_premailer, subscriber_options)

    # html = LinkRenamer.convert(compiled_mustache, link_prefix)
    # html
  end

  def campaign_url
    host = Rails.application.routes.default_url_options[:host]
    "#{host}/campaigns/#{id}"
  end

  def campaign_api_url
    host = Rails.application.routes.default_url_options[:host]
    "#{host}/api/v1/apps/#{app.key}/messages/#{id}"
  end

  PREMAILER_TOKEN_PURPOSE = "campaign_premailer"
  PREMAILER_TOKEN_HEADER = "X-Premailer-Token"

  def self.premailer_verifier
    Rails.application.message_verifier(PREMAILER_TOKEN_PURPOSE)
  end

  def self.premailer_token_valid?(token, app_key:, campaign_id:)
    return false unless token.is_a?(String) && token.present?

    premailer_verifier.verified(token, purpose: PREMAILER_TOKEN_PURPOSE) == [app_key.to_s, campaign_id.to_s]
  end

  def premailer_token
    self.class.premailer_verifier.generate(
      [app.key.to_s, id.to_s], purpose: PREMAILER_TOKEN_PURPOSE, expires_in: 10.minutes
    )
  end

  def apply_premailer(opts = {})
    host = Rails.application.routes.default_url_options[:host]
    skip_track_image = opts[:exclude_gif] ? "exclude_gif=true" : nil
    premailer_url = ["#{host}/apps/#{app.key}/premailer/#{id}", skip_track_image].join("?")
    url = URI.parse(premailer_url)
    headers = { PREMAILER_TOKEN_HEADER => premailer_token }
    update_column(:premailer, clean_inline_css(url, trusted_origin: url, headers: headers))
  end

  # will remove content blocks text
  def clean_inline_css(url, trusted_origin: nil, headers: {})
    html = fetch_premailer_html(url.to_s, trusted_origin: trusted_origin, headers: headers)
    document = Roadie::Document.new html
    new_html = document.transform

    doc = Nokogiri::HTML(new_html)
    # rename active sotrage url to absolute for email readers
    doc.xpath("//img").each do |img|
      image_url = "#{Chaskiq::Config.get('HOST')}#{img['src']}"
      url = image_url.include?("rails/active_storage") ? image_url : img["src"]
      img["src"] = url
    end

    doc.to_html
  end

  # The premailer page is the app's own view: fetched with SafeDownload limits, redirects only
  # within the same origin; no page - PremailerFetchError (the job fails, as with URI.open).
  def fetch_premailer_html(url, trusted_origin: nil, headers: {})
    origin = URI.parse(url)
    same_origin = ->(uri) { uri.origin.casecmp?(origin.origin) }
    body = MessageApis::SafeDownload.fetch(
      url, headers: headers, allow_own_host: true, url_allowed: same_origin, trusted_origin: trusted_origin
    )
    raise PremailerFetchError, "premailer page not fetched: #{url}" unless body

    body.read
  end

  def attributes_for_template(subscriber)
    subscriber_url = "#{campaign_url}/subscribers/#{subscriber.encoded_id}"
    track_image    = "#{campaign_api_url}/tracks/#{subscriber.encoded_id}/open.gif"

    {
      email: subscriber.email,
      campaign_url: campaign_url,
      campaign_unsubscribe: "#{subscriber_url}/delete",
      campaign_subscribe: "#{campaign_url}/subscribers/new",
      campaign_description: description.to_s,
      track_image_url: track_image
    }
  end

  def broadcast_event
    key = app.key
    EventsChannel.broadcast_to(key, {
      type: "campaigns",
      data: {
        campaign: id,
        state: "sent",
        ts: Time.now.to_i
      }
    }.as_json)
  end

  def hidden_constraints
    nil
  end

  def from_email
    campaign_outgoing_email
  end

  def self.decode_email(address)
    # "campaigns-#{app.key}-#{id}@#{app.outgoing_email_domain}"

    addr, = address.split("@")
    _, encoded = addr.split("+")
    app_key, campaign_id = decoded_email(encoded).split("-")
    app = App.find_by(key: app_key)
    app.campaigns.find(campaign_id)
  rescue StandardError => e
    Rails.logger.error("error on decoding campaign email #{e}")
    nil
  end

  def self.encode_email(address)
    URLcrypt.encode(address)
  end

  def self.decoded_email(address)
    URLcrypt.decode(address)
  end

  def campaign_outgoing_email
    self[:from_email] ||
      (if app.outgoing_email_domain.present?
         part = "#{app.key}-#{id}"
         "campaigns+#{self.class.encode_email(part)}@#{app.outgoing_email_domain}"
       else
         ""
       end)
  end
end
