# frozen_string_literal: true

# Engine controllers are extended in to_prepare so the change survives code
# reloading (Rails guides, "Overriding Models and Controllers").
Rails.application.config.to_prepare do
  ActiveStorage::DirectUploadsController.prepend(ActiveStorageDirectUploadLimit)
end
