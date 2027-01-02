# frozen_string_literal: true

require "json"
require "yaml"

module ParseBudgets
  METRICS = %w[time_ms peak_rss_kb allocated_objects].freeze

  module_function

  def expected_inputs(corpus, budgets)
    case corpus
    when "fixtures"
      budgets.keys
    when "postsvg"
      manifest = YAML.safe_load_file(File.join(__dir__, "corpus.yml"))
      manifest.fetch("files").map { |entry| entry.fetch("path") }
    else
      abort("unknown corpus: #{corpus}")
    end
  end

  def check(report, budgets)
    abort("unsupported summary version") unless report["schema_version"] == 1

    inputs = report.fetch("inputs")
    expected = expected_inputs(report.fetch("corpus"), budgets)
    (expected | inputs.keys).flat_map do |name|
      limits = budgets[name.delete_prefix("spec/fixtures/")]
      violations(name, inputs[name], limits)
    end
  end

  def violations(name, metrics, limits)
    return ["#{name}: missing budget"] unless limits
    return ["#{name}: missing result"] unless metrics
    return ["#{name}: #{metrics['error']}"] if metrics["error"]

    METRICS.filter_map do |key|
      violation(name, key, metrics[key], limits.fetch(key))
    end
  end

  def violation(name, key, value, limit)
    if !value.is_a?(Numeric) || value.negative?
      "#{name}: missing or invalid #{key}"
    elsif value > limit
      "#{name}: #{key} #{value} exceeds #{limit}"
    end
  end
end

if $PROGRAM_NAME == __FILE__
  summary = ARGV.fetch(0, File.expand_path("../tmp/summary.json", __dir__))
  budgets = YAML.safe_load_file(File.join(__dir__, "budgets.yml"))
  errors = ParseBudgets.check(JSON.parse(File.read(summary)), budgets)
  abort(errors.join("\n")) unless errors.empty?
end
