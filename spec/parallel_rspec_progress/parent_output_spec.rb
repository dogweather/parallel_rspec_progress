# frozen_string_literal: true

require "spec_helper"

RSpec.describe ParallelRspecProgress::ParentOutput do
  subject(:filter) { described_class.new }

  it "records the process count and hides the banner" do
    leaked = filter.consume("10 processes for 27 specs, ~ 2 specs per process\n")

    expect(leaked).to eq("")
    expect(filter.process_count).to eq(10)
  end

  it "hides the singular process banner" do
    leaked = filter.consume("1 process for 1 spec, ~ 1 spec per process\n")

    expect(leaked).to eq("")
    expect(filter.process_count).to eq(1)
  end

  it "hides Took and Tests Failed, including a colored failure line" do
    filter.consume("\nTook 3 seconds (0:03)\n")
    leaked = filter.consume("\e[31mTests Failed\e[0m\n")

    expect(leaked).to eq("")
    expect(filter.finish).to eq("")
  end

  it "keeps output that is not runner bookkeeping" do
    leaked = filter.consume("rspec: cannot load such file\n")

    expect(leaked).to include("cannot load such file")
  end
end
