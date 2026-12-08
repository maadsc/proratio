# Only a SHA-256 digest of the token is stored: a database leak does not leak
# usable credentials. (A fast hash is fine: the token is 32 random bytes, not
# a human-chosen password.)
class ApiKey < ApplicationRecord
  validates :name, presence: true

  def self.issue!(name:, rate_limit_per_minute: 600)
    token = "sk_#{SecureRandom.base58(32)}"
    key = create!(name:, token_digest: digest(token), rate_limit_per_minute:)
    [ key, token ]
  end

  def self.authenticate(token)
    return if token.blank?

    find_by(token_digest: digest(token), active: true)
  end

  def self.digest(token) = OpenSSL::Digest::SHA256.hexdigest(token)
end
