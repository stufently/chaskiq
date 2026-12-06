# frozen_string_literal: true

module Api
  module V1
    class DirectUploadsController < ActiveStorage::DirectUploadsController
      protect_from_forgery with: :exception
      skip_before_action :verify_authenticity_token

      REQUIRED_BLOB_ATTRIBUTES = %i[filename byte_size checksum].freeze
      # byte_size is stored in a bigint column
      MAX_BYTE_SIZE = (2**63) - 1
      # Anonymous visitor uploads; override with MAX_UPLOAD_SIZE (bytes)
      DEFAULT_MAX_UPLOAD_SIZE = 20.megabytes

      rescue_from ActionController::ParameterMissing do |e|
        render_upload_error(e.message, :bad_request)
      end

      def create
        args = blob_args
        error = invalid_blob_args(args)
        return render_upload_error(error, :unprocessable_content) if error

        args[:byte_size] = args[:byte_size].to_s.to_i
        ActiveStorage::Current.url_options = { host: Chaskiq::Config.fetch("HOST", nil) }
        blob = ActiveStorage::Blob.create_before_direct_upload!(**args)
        render json: direct_upload_json(blob)
      rescue ActiveRecord::RecordInvalid => e
        render_upload_error(e.record.errors.full_messages.to_sentence, :unprocessable_content)
      end

      private

      def invalid_blob_args(args)
        missing = REQUIRED_BLOB_ATTRIBUTES.select { |key| args[key].blank? }
        return "missing blob attributes: #{missing.join(', ')}" if missing.any?

        return "byte_size must be a non-negative integer" unless valid_byte_size?(args[:byte_size])

        "byte_size exceeds the #{max_upload_size} bytes limit" if args[:byte_size].to_s.to_i > max_upload_size
      end

      def max_upload_size
        Integer(Chaskiq::Config.fetch("MAX_UPLOAD_SIZE", DEFAULT_MAX_UPLOAD_SIZE).to_s, 10)
      rescue ArgumentError
        DEFAULT_MAX_UPLOAD_SIZE
      end

      def valid_byte_size?(value)
        value = value.to_s
        value.match?(/\A\d+\z/) && value.to_i <= MAX_BYTE_SIZE
      end

      def render_upload_error(message, status)
        render json: { errors: [{ message: message, data: {} }] }, status: status
      end

      def direct_upload_json(blob)
        blob.as_json(root: false, methods: :signed_id)
            .merge(service_url: rails_blob_path(blob))
            .merge(direct_upload: {
                     url: blob.service_url_for_direct_upload,
                     headers: blob.service_headers_for_direct_upload
                   })
      end
    end
  end
end
