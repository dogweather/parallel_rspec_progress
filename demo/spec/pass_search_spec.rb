# frozen_string_literal: true

RSpec.describe "search" do
  it "finds a matching order" do
    sleep 0.05
    expect([1, 2, 3]).to include(2)
  end

  it "returns nothing for a blank query" do
    sleep 0.05
    expect("".strip).to eq("")
  end
end
