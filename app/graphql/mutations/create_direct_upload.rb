# frozen_string_literal: true

module Mutations
  class CreateDirectUpload < GraphQL::Schema::Mutation
    class CreateDirectUploadInput < GraphQL::Schema::InputObject
      description "File information required to prepare a direct upload"
      argument :filename, String, "Original file name", required: true
      argument :byte_size, Int, "File size (bytes)", required: true
      argument :checksum, String, "MD5 file checksum as base64", required: true
      argument :content_type, String, "File content type", required: true
    end

    argument :input, CreateDirectUploadInput, required: true

    class DirectUpload < GraphQL::Schema::Object
      description "Represents direct upload credentials"

      field :url, String, "Upload URL", null: false
      field :service_url, String, "Service URL", null: false
      field :headers, String,
            "HTTP request headers (JSON-encoded)",
            null: false
      field :blob_id, ID, "Created blob record ID", null: false
      field :signed_blob_id, ID,
            "Created blob record signed ID",
            null: false
    end

    field :direct_upload, DirectUpload, null: false

    def resolve(input:)
      check_upload_allowed!(input[:byte_size])

      ActiveStorage::Current.url_options = { host: Chaskiq::Config.fetch("HOST", nil) }
      blob = ActiveStorage::Blob.create_before_direct_upload!(**input)
      {
        direct_upload: {
          url: blob.service_url_for_direct_upload,
          service_url: Rails.application.routes.url_helpers.rails_blob_path(blob),
          # NOTE: we pass headers as JSON since they have no schema
          headers: blob.service_headers_for_direct_upload.to_json,
          blob_id: blob.id,
          signed_blob_id: blob.signed_id
        }
      }
    end

    private

    # Agents (bearer token or CSRF-checked session on /graphql) keep uploads
    # of any size, such as contact CSV imports. Anonymous callers and widget
    # visitors (/api/graphql) get the shared size limit and one blob per request.
    def check_upload_allowed!(byte_size)
      agent = context[:current_user].is_a?(Agent) && !context[:from_api]
      error = DirectUploadLimit.byte_size_error(byte_size, limit: agent ? nil : DirectUploadLimit.max_bytes)
      raise GraphQL::ExecutionError, error if error
      return if agent

      raise GraphQL::ExecutionError, "only one direct upload per request" if context[:direct_upload_created]

      context[:direct_upload_created] = true
    end
  end
end
