require "rails_helper"

RSpec.describe "API v1" do
  let(:credentials) { ApiKey.issue!(name: "spec", rate_limit_per_minute: 100) }
  let(:token) { credentials.last }
  let(:headers) { { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" } }

  before { create(:plan, :with_api_calls, code: "team", unit_amount_minor: 4_900) }

  def json = response.parsed_body

  def create_customer(ref = "cus_northwind", extra_headers = {})
    post "/api/v1/customers", headers: headers.merge(extra_headers), params: {
      customer: { external_ref: ref, name: "Northwind Labs", email: "billing@northwind.test", currency: "EUR", country: "DE", tax_rate: "0.19" }
    }.to_json
  end

  it "requires a valid bearer token and answers with problem+json" do
    get "/api/v1/invoices"
    expect(response).to have_http_status(:unauthorized)
    expect(response.media_type).to eq("application/problem+json")
    expect(json).to include("title" => "Unauthorized", "status" => 401)
  end

  it "creates a customer and a subscription, and exposes the invoice" do
    create_customer
    expect(response).to have_http_status(:created)
    expect(json).to include("id" => "cus_northwind", "payment_reference" => a_string_matching(/\APRT-/))

    post "/api/v1/subscriptions", headers:, params: { subscription: { customer: "cus_northwind", plan: "team", quantity: 3 } }.to_json
    expect(response).to have_http_status(:created)

    get "/api/v1/invoices", headers:, params: { customer: "cus_northwind" }
    invoice = json["data"].sole
    expect(invoice).to include("subtotal" => 14_700, "tax" => 2_793, "total" => 17_493, "currency" => "EUR")
    expect(invoice["lines"].sole).to include("kind" => "subscription", "quantity" => "3.0", "amount" => 14_700)
  end

  it "previews a change with the same numbers it then bills" do
    create_customer
    post "/api/v1/subscriptions", headers:, params: { subscription: { customer: "cus_northwind", plan: "team" } }.to_json
    id = json["id"]

    post "/api/v1/subscriptions/#{id}/preview", headers:, params: { quantity: 5 }.to_json
    preview = json["proration"]
    patch "/api/v1/subscriptions/#{id}", headers:, params: { subscription: { quantity: 5 } }.to_json

    expect(json["quantity"]).to eq(5)
    expect(json["proration"]).to eq(preview)
  end

  describe "Idempotency-Key" do
    it "replays the stored response instead of creating twice" do
      create_customer("cus_once", "Idempotency-Key" => "create-cus-once")
      first = response.body
      create_customer("cus_once", "Idempotency-Key" => "create-cus-once")

      expect(response).to have_http_status(:created)
      expect(response.headers["Idempotent-Replayed"]).to eq("true")
      expect(response.body).to eq(first)
      expect(Customer.where(external_ref: "cus_once").count).to eq(1)
    end

    it "refuses to reuse a key for a different request" do
      create_customer("cus_a", "Idempotency-Key" => "k1")
      create_customer("cus_b", "Idempotency-Key" => "k1")
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["title"]).to eq("Idempotency key reused")
    end

    it "stores and replays errors too" do
      post "/api/v1/subscriptions", headers: headers.merge("Idempotency-Key" => "k2"),
                                    params: { subscription: { customer: "cus_missing", plan: "team" } }.to_json
      expect(response).to have_http_status(:not_found)
      post "/api/v1/subscriptions", headers: headers.merge("Idempotency-Key" => "k2"),
                                    params: { subscription: { customer: "cus_missing", plan: "team" } }.to_json
      expect(response).to have_http_status(:not_found)
      expect(response.headers["Idempotent-Replayed"]).to eq("true")
    end
  end

  it "ingests usage in batches with per-event results" do
    create_customer
    now = Time.current.utc
    post "/api/v1/usage_events", headers:, params: { events: [
      { customer: "cus_northwind", feature_key: "api_calls", quantity: 10, occurred_at: now.iso8601, idempotency_key: "e1" },
      { customer: "cus_northwind", feature_key: "api_calls", quantity: 10, occurred_at: now.iso8601, idempotency_key: "e1" },
      { customer: "cus_unknown", feature_key: "api_calls", quantity: 1, occurred_at: now.iso8601, idempotency_key: "e2" }
    ] }.to_json

    expect(response).to have_http_status(:multi_status)
    expect(json).to include("accepted" => 1, "duplicates" => 1)
    expect(json["rejected"]).to eq([ { "index" => 2, "error" => "unknown customer" } ])
  end

  it "paginates invoices with a keyset cursor" do
    customer = create(:customer, tax_rate: 0)
    invoices = Array.new(5) { open_invoice_for(customer, "10.00") }

    get "/api/v1/invoices", headers:, params: { limit: 2 }
    expect(json["data"].pluck("id")).to eq([ invoices[4].id, invoices[3].id ])
    expect(json["has_more"]).to be(true)

    get "/api/v1/invoices", headers:, params: { limit: 2, starting_after: json["data"].last["id"] }
    expect(json["data"].pluck("id")).to eq([ invoices[2].id, invoices[1].id ])
  end

  it "answers entitlements conditionally" do
    create_customer
    get "/api/v1/customers/cus_northwind/entitlements", headers: headers
    etag = response.headers["ETag"]
    expect(json).to include("active" => false)

    get "/api/v1/customers/cus_northwind/entitlements", headers: headers.merge("If-None-Match" => etag)
    expect(response).to have_http_status(:not_modified)
  end

  it "rate limits per API key" do
    _key, limited = ApiKey.issue!(name: "tiny", rate_limit_per_minute: 2)
    3.times { get "/api/v1/invoices", headers: { "Authorization" => "Bearer #{limited}" } }

    expect(response).to have_http_status(:too_many_requests)
    expect(response.headers["Retry-After"].to_i).to be_positive
    expect(response.headers["RateLimit-Remaining"]).to eq("0")
  end
end
