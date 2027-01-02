# frozen_string_literal: true

require "tempfile"
require_relative "../../benchmark/check_budgets"
require_relative "../../benchmark/measure"

RSpec.describe ParseBudgets do
  let(:directory) { File.expand_path("../../benchmark", __dir__) }
  let(:budgets) { YAML.safe_load_file(File.join(directory, "budgets.yml")) }
  let(:inputs) { budgets.transform_values(&:dup) }
  let(:summary) do
    { "schema_version" => 1, "corpus" => "fixtures", "inputs" => inputs }
  end

  def check_summary
    Tempfile.create("summary") do |file|
      file.write(JSON.generate(summary))
      file.close
      Open3.capture2e(RbConfig.ruby, File.join(directory, "check_budgets.rb"),
                      file.path)
    end
  end

  it "accepts measurements at every limit" do
    output, status = check_summary
    expect(status).to be_success, output
  end

  %w[time_ms peak_rss_kb allocated_objects].each do |metric|
    it "exits non-zero and identifies the input exceeding #{metric}" do
      inputs.fetch("img.ps x8")[metric] += 1
      output, status = check_summary
      expect(status.exitstatus).to eq(1)
      expect(output).to include("img.ps x8: #{metric}", "exceeds")
    end
  end

  it "rejects missing measurements and incomplete runs" do
    inputs.delete("img.ps x8")
    inputs.fetch("img.ps x30").delete("peak_rss_kb")
    expect(described_class.check(summary, budgets)).to contain_exactly(
      "img.ps x8: missing result", "img.ps x30: missing or invalid peak_rss_kb"
    )
  end

  it "applies the fixture budgets to every pinned corpus input" do
    summary["corpus"] = "postsvg"
    manifest = YAML.safe_load_file(File.join(directory, "corpus.yml"))
    summary["inputs"] = manifest.fetch("files").to_h do |entry|
      path = entry.fetch("path")
      [path, inputs.fetch(path.delete_prefix("spec/fixtures/"))]
    end
    expect(described_class.check(summary, budgets)).to be_empty
  end

  it "uses the macOS fallback when ps is missing" do
    stub_const("RUBY_PLATFORM", "arm64-darwin")
    allow(Gem).to receive(:win_platform?).and_return(false)
    allow(ParseBenchmark).to receive(:process_rss).and_raise(Errno::ENOENT)
    expect(ParseBenchmark.rss_method).to eq(:darwin)
  end

  it "uses the macOS fallback when ps returns no RSS" do
    stub_const("RUBY_PLATFORM", "arm64-darwin")
    allow(Gem).to receive(:win_platform?).and_return(false)
    allow(ParseBenchmark).to receive(:process_rss).and_return(0)
    expect(ParseBenchmark.rss_method).to eq(:darwin)
  end

  it "reports unavailable RSS on Windows without invoking ps" do
    stub_const("RUBY_PLATFORM", "x64-mingw-ucrt")
    allow(Gem).to receive(:win_platform?).and_return(true)
    allow(ParseBenchmark).to receive(:process_rss)
    expect(ParseBenchmark.rss_method).to eq(:unavailable)
    expect(ParseBenchmark).not_to have_received(:process_rss)
  end

  it "raises a recoverable error if all child samples are empty" do
    allow(ParseBenchmark).to receive(:process_rss).and_return(0)
    child = instance_double(Process::Waiter, pid: 123, join: true)
    expect { ParseBenchmark.sample_rss(child) }
      .to raise_error(RuntimeError, "could not sample peak RSS")
  end

  it "fails the budget check when the worker cannot measure RSS" do
    allow(ParseBenchmark).to receive(:rss_method).and_return(:unavailable)
    inputs["img.ps x8"] = ParseBenchmark.measure("0 0 moveto", :ruby)
    expect(described_class.check(summary, budgets))
      .to eq(["img.ps x8: peak RSS unavailable"])
  end

  it "accepts the metrics emitted by a worker" do
    result = ParseBenchmark.measure(read_fixture("ps2svg/colors.ps"), :ruby)
    expect(result).to include("time_ms" => be_positive,
                              "allocated_objects" => be_positive)
    if ParseBenchmark.rss_method == :unavailable
      expect(result).to include("error" => "peak RSS unavailable")
    else
      expect(result.fetch("peak_rss_kb")).to be_positive
    end
  end
end
