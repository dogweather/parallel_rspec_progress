# frozen_string_literal: true

require "spec_helper"
require "shellwords"

RSpec.describe ParallelRspecProgress::CLI do
  def plan(argv, output: StringIO.new)
    described_class.new(output: output).plan(argv)
  end

  let(:hook) { File.expand_path("../../lib/parallel_rspec_progress/child_hook.rb", __dir__) }

  it "injects the formatter with -o and forwards runner arguments" do
    result = plan(["spec", "-n", "10"])

    expect(result[:mode]).to eq(:fuubar)
    expect(result[:args]).to include("spec", "-n", "10", "-o")
    injected = Shellwords.shellsplit(result[:args].last)
    expect(injected).to include("-r", hook, "--format", "ParallelRspecProgress::EventFormatter")
  end

  it "parses processes mode without forwarding that flag" do
    result = plan(["--mode", "processes", "spec", "-n", "4"])

    expect(result[:mode]).to eq(:processes)
    expect(result[:args]).not_to include("--mode", "processes")
    expect(result[:args]).to include("spec", "-n", "4")
  end

  it "merges into an existing -o value" do
    result = plan(["spec", "-o", "--tag focus"])
    value = result[:args][result[:args].index("-o") + 1]

    expect(Shellwords.shellsplit(value)).to include("--tag", "focus", "--format", "ParallelRspecProgress::EventFormatter")
  end

  it "inserts formatter args between the two -- markers" do
    result = plan(["--", "--tag", "focus", "--", "spec"])

    expect(result[:args]).to eq(
      [
        "--",
        "-r",
        hook,
        "--format",
        "ParallelRspecProgress::EventFormatter",
        "--tag",
        "focus",
        "--",
        "spec"
      ]
    )
  end

  it "puts -o in front of a single -- so the files stay files" do
    result = plan(["-n", "2", "--", "spec"])
    dash = result[:args].index("--")
    flag = result[:args].index("-o")

    expect(flag).to be < dash
    expect(result[:args][(dash + 1)..]).to eq(["spec"])
    expect(Shellwords.shellsplit(result[:args][flag + 1])).to include(
      "-r", hook, "--format", "ParallelRspecProgress::EventFormatter"
    )
  end

  it "drops --quiet unless --verbose is also present" do
    expect(plan(["spec", "--quiet"])[:args]).not_to include("--quiet")

    both = plan(["spec", "--verbose", "--quiet"])
    expect(both[:args]).to include("--verbose", "--quiet")
  end

  it "rejects --serialize-stdout" do
    error = StringIO.new
    status = described_class.new(output: StringIO.new, error_output: error).run(["spec", "--serialize-stdout"])

    expect(status).to eq(1)
    expect(error.string).to include("serialize-stdout")
  end

  it "rejects an unknown mode" do
    error = StringIO.new
    status = described_class.new(output: StringIO.new, error_output: error).run(["--mode", "dots"])

    expect(status).to eq(1)
    expect(error.string).to include("fuubar or processes")
  end

  it "prints help and does not spawn" do
    output = StringIO.new
    status = described_class.new(output: output).run(["--help"])

    expect(status).to eq(0)
    expect(output.string).to include("parallel_rspec_progress spec -n 10")
  end
end
