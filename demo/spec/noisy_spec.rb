# frozen_string_literal: true

RSpec.describe "noisy" do
  it "prints from the example" do
    puts "HELLO_FROM_SPEC_SHOULD_NOT_APPEAR"
    warn "WARN_FROM_SPEC_SHOULD_NOT_APPEAR"
    expect(1).to eq(1)
  end
end
