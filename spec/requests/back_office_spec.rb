require "rails_helper"

RSpec.describe "Back office" do
  let(:modern_browser) { "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36" }

  it "renders every page" do
    customer = create(:customer, tax_rate: "0.2")
    subscription = subscribe(customer, create(:plan, :with_api_calls), start_on: Date.current)
    payment = bank_payment("13.37", payer_name: "UNKNOWN", match_status: "suspense")

    [ "/admin", "/admin/customers", "/admin/customers/#{customer.id}", "/admin/invoices/#{subscription.invoices.sole.id}",
      "/admin/payments", "/admin/payments/#{payment.id}", "/admin/revenue", "/health", "/metrics" ].each do |path|
      get path, headers: { "User-Agent" => modern_browser }
      expect(response).to have_http_status(:ok), "#{path} returned #{response.status}"
    end
    expect(response.body).to include("proratio_payments_unreconciled")
  end

  it "allocates a payment by hand" do
    customer = create(:customer, tax_rate: 0)
    invoice = open_invoice_for(customer, "50.00")
    payment = bank_payment("50.00", match_status: "suspense")

    post "/admin/payments/#{payment.id}/allocate", params: { allocations: { invoice.id => "50.00" } },
                                                   headers: { "User-Agent" => modern_browser }

    expect(response).to redirect_to("/admin/payments")
    expect(invoice.reload.status).to eq("paid")
    expect(PaymentAllocation.sole).to have_attributes(method: "manual", allocated_by: "operator")
  end
end
