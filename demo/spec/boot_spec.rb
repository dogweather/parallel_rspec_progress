# frozen_string_literal: true

RSpec.configure do |config|
  config.before(:suite) { raise "suite blew up" }
end

RSpec.describe "boot" do
  it "works" do
    expect(1).to eq(1)
  end
end
