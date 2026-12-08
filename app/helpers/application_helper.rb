module ApplicationHelper
  # Integer minor units in, exact formatted amount out: 1,234.50 EUR, 12,000 JPY.
  def money(minor, currency)
    return "" if minor.nil?

    amount = Money.new(minor, currency).amount_string
    sign = amount.start_with?("-") ? "-" : ""
    whole, fraction = amount.delete_prefix("-").split(".")
    "#{sign}#{number_with_delimiter(whole)}#{".#{fraction}" if fraction} #{currency}"
  end

  def status_badge(status) = tag.span(status.to_s.humanize, class: "badge badge-#{status}")
end
