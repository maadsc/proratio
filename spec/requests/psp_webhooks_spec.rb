require "rails_helper"

RSpec.describe "PSP webhooks" do
  let(:secret) { Rails.configuration.x.psp.webhook_secret }
  let(:customer) { create(:customer, tax_rate: 0) }
  let(:invoice) { open_invoice_for(customer, "58.80") }
  let(:payload) do
    { id: "evt_123", type: "charge.succeeded", created: Time.current.to_i,
      data: { charge_id: "ch_abc", amount: 5_880, currency: "EUR", metadata: { invoice_number: invoice.number } } }
  end

  def deliver(payload, signature: nil)
    body = payload.to_json
    post "/webhooks/psp", params: body, headers: { "Content-Type" => "application/json",
                                                    "Psp-Signature" => signature || Webhooks::Signature.header(body, secrets: [ secret ]) }
  end


  it "stores the event once, acknowledges at once and processes it in a job" do
    deliver(payload)
    expect(response).to have_http_status(:accepted)
    deliver(payload)
    expect(response).to have_http_status(:ok)

    expect(InboundEvent.count).to eq(1)
    Psp::ProcessEventJob.drain
    expect(invoice.reload.status).to eq("paid")
  end

  it "rejects unsigned or forged requests" do
    deliver(payload, signature: "t=1,v1=deadbeef")
    expect(response).to have_http_status(:unauthorized)
    expect(InboundEvent.count).to eq(0)
  end
end
