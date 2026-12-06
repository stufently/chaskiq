# frozen_string_literal: true

# Prepended to ActiveStorage::DirectUploadsController (see
# config/initializers/active_storage_direct_uploads.rb): the anonymous
# /rails/active_storage/direct_uploads route gets the shared size limit.
# Api::V1::DirectUploadsController defines its own #create and is unaffected.
module ActiveStorageDirectUploadLimit
  def create
    blob = params[:blob]
    if blob.is_a?(ActionController::Parameters)
      error = DirectUploadLimit.byte_size_error(blob[:byte_size])
      return render json: { errors: [{ message: error, data: {} }] }, status: :unprocessable_content if error
    end

    super
  end
end
