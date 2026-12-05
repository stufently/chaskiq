# frozen_string_literal: true

module Api
  module V1
    class DirectUploadsController < ActiveStorage::DirectUploadsController
      protect_from_forgery with: :exception
      skip_before_action :verify_authenticity_token

      REQUIRED_BLOB_ATTRIBUTES = %i[filename byte_size checksum].freeze
      # byte_size is a bigint column; longer numbers overflow it
      BYTE_SIZE_FORMAT = /\A\d{1,18}\z/

      rescue_from ActionController::ParameterMissing do |e|
        render_upload_error(e.message, :bad_request)
      end

      def create
        args = blob_args
        error = invalid_blob_args(args)
        return render_upload_error(error, :unprocessable_content) if error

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

        "byte_size must be a non-negative integer" unless args[:byte_size].to_s.match?(BYTE_SIZE_FORMAT)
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
