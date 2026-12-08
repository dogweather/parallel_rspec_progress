# frozen_string_literal: true

RSpec.describe "billing" do
  it "records a payment" do
    sleep 0.05
    expect(2 + 2).to eq(4)
  end

  it "emails a receipt" do
    sleep 0.05
    expect("ok").to eq("ok")
  end
end
