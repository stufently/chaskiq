# frozen_string_literal: true

module Mutations
  class CreateUrlUpload < GraphQL::Schema::Mutation
    include DirectUploadGuard

    MAX_DOWNLOAD_BYTES = 100 * 1024 * 1024
    private_constant :MAX_DOWNLOAD_BYTES

    class CreateUrlUploadInput < GraphQL::Schema::InputObject
      description "File information required to prepare a direct upload"

      argument :url, String, "remote Url file", required: true
    end

    argument :input, CreateUrlUploadInput, required: true

    class UrlUpload < GraphQL::Schema::Object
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

    field :direct_upload, UrlUpload, null: false

    def download_to_file(uri)
      max_bytes = agent_upload? ? MAX_DOWNLOAD_BYTES : [DirectUploadLimit.max_bytes, MAX_DOWNLOAD_BYTES].min
      stream = MessageApis::SafeDownload.fetch(uri, max_bytes: max_bytes)
      raise GraphQL::ExecutionError, "Unable to download the file" unless stream

      Tempfile.new.tap do |file|
        file.binmode
        IO.copy_stream(stream, file)
        stream.close
        file.rewind
      end
    end

    def resolve(input:)
      claim_anonymous_upload!
      tmp_img = download_to_file(input.url)

      file = ActionDispatch::Http::UploadedFile.new(
        tempfile: tmp_img,
        filename: File.basename(tmp_img)
      )

      blob = ActiveStorage::Blob.create_and_upload!(
        io: file,
        filename: file.original_filename,
        content_type: file.content_type,
        identify: false
      )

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
  end
end

# add this mutation to your Mutation type
# field :create_direct_upload, mutation: CreateUrlUpload
