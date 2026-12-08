class Current < ActiveSupport::CurrentAttributes
  attribute :correlation_id, :api_key, :actor
end
