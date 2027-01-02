# frozen_string_literal: true

require "yaml"

RSpec.describe "benchmark workflow" do # rubocop:disable RSpec/DescribeClass
  let(:workflow) do
    path = File.expand_path("../../.github/workflows/benchmark.yml", __dir__)
    YAML.safe_load_file(path)
  end
  let(:steps) { workflow.fetch("jobs").fetch("benchmark").fetch("steps") }
  let(:triggers) { workflow.fetch("on") }

  it "rechecks pull requests when labels change" do
    expect(triggers.dig("pull_request", "types"))
      .to include("opened", "synchronize", "reopened", "labeled", "unlabeled")
  end

  it "allows the override label to excuse only the budget check" do
    check = "bundle exec ruby benchmark/check_budgets.rb tmp/summary.json"
    override = "${{ github.event_name == 'pull_request' && " \
               "contains(github.event.pull_request.labels.*.name, " \
               "'perf-budget-override') }}"
    expect(steps.filter_map { |step| step["run"] })
      .to eq(["bundle exec rake bench", check])
    allowed = steps.select { |step| step["continue-on-error"] }
    expect(allowed).to contain_exactly(
      include("run" => check, "continue-on-error" => override),
    )
  end

  it "uploads the nightly summary before enforcing budgets" do
    expect(triggers.fetch("schedule")).to contain_exactly(
      "cron" => match(/\A\d+ \d+ \* \* \*\z/),
    )
    expect(steps).to end_with(
      include("uses" => start_with("actions/upload-artifact@"),
              "if" => "github.event_name == 'schedule'",
              "with" => include("name" => "bench-summary",
                                "path" => "tmp/summary.json")),
      include("run" => include("check_budgets.rb")),
    )
  end
end
