# frozen_string_literal: true

require_relative "operator_inventory"

# Version-stamped artifacts: data/coverage.yml is keyed by
# Eikogram::Postscript::VERSION and docs/operators.adoc is rendered from the
# same vocabulary. Both must equal what the generators produce for the
# version in lib/eikogram/postscript/version.rb.
module ReleaseCheck
  module_function

  def violations(coverage_path: OperatorInventory::COVERAGE_DATA,
                 doc_path: OperatorInventory::DOC)
    version = Eikogram::Postscript::VERSION
    coverage = OperatorInventory.render_coverage(coverage_path)
    [
      stale("data/coverage.yml", coverage_path, coverage,
            "lags Eikogram::Postscript::VERSION #{version}"),
      stale("docs/operators.adoc", doc_path, OperatorInventory.render,
            "lags the operator vocabulary"),
    ].compact
  end

  def stale(name, path, expected, reason)
    return if File.file?(path) && File.read(path) == expected

    "#{name} #{reason}; run bundle exec rake release:prepare"
  end
end
