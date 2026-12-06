# frozen_string_literal: true

# Size limit for blobs created before a direct upload. The single source for
# /api/v1/direct_uploads, the createDirectUpload mutation and Active Storage's
# /rails/active_storage/direct_uploads. Override with MAX_UPLOAD_SIZE (bytes).
module DirectUploadLimit
  DEFAULT_MAX_BYTES = 20.megabytes
  # byte_size is stored in a bigint column
  MAX_COLUMN_BYTES = (2**63) - 1

  module_function

  def max_bytes
    Integer(Chaskiq::Config.fetch("MAX_UPLOAD_SIZE", DEFAULT_MAX_BYTES).to_s, 10)
  rescue ArgumentError
    DEFAULT_MAX_BYTES
  end

  # Returns an error message for an invalid or oversized byte_size, or nil.
  # Pass limit: nil to check only that the value fits the column.
  def byte_size_error(value, limit: max_bytes)
    value = value.to_s
    return "byte_size must be a non-negative integer" unless value.match?(/\A\d+\z/) && value.to_i <= MAX_COLUMN_BYTES

    "byte_size exceeds the #{limit} bytes limit" if limit && value.to_i > limit
  end
end
