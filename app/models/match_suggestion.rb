class MatchSuggestion < ApplicationRecord
  belongs_to :payment

  def proposed? = status == "proposed"
end
