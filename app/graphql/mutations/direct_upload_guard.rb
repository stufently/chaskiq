# frozen_string_literal: true

module Mutations
  # Shared checks for the mutations that create blobs (createDirectUpload,
  # createUrlUpload). Agents (bearer token or CSRF-checked session on
  # /graphql) keep uploads of any size, such as contact CSV imports. Anonymous
  # callers and messenger visitors (/api/graphql) get DirectUploadLimit and
  # one blob per request, so aliases cannot create several blobs at once.
  module DirectUploadGuard
    private

    def agent_upload?
      context[:current_user].is_a?(Agent) && !context[:from_api]
    end

    def claim_anonymous_upload!
      return if agent_upload?
      raise GraphQL::ExecutionError, "only one upload per request" if context[:anonymous_upload_claimed]

      context[:anonymous_upload_claimed] = true
    end
  end
end
