# frozen_string_literal: true

require "yaml"
require_relative "../lib/eikogram/postscript"

# Generates the operator inventory from the vocabulary and class registry.
module OperatorInventory
  DOC = File.expand_path("../docs/operators.adoc", __dir__)
  COVERAGE_DATA = File.expand_path("../data/coverage.yml", __dir__)
  COVERAGE_HEADER = <<~YAML
    # Generated; do not edit. Regenerate with
    # `bundle exec rake vocabulary:coverage`.
    # Operator counts per gem version: total vocabulary entries, those with a
    # gem class (modeled) and those yielding UnknownOperator (unknown).
  YAML
  INTRO = "This page is generated; do not edit. Regenerate with " \
          "`bundle exec rake vocabulary:doc`. It is built from " \
          "`data/guide_operators.yml` (PostScript Language Guide) and " \
          "`data/operator_overrides.yml`, and lists each operator with " \
          "the gem class that models it or `UnknownOperator` when no class " \
          "is registered (the parser then yields " \
          "`Eikogram::Postscript::Model::UnknownOperator`)."
  COVERAGE = "Coverage is grouped by introduction level, not cumulative " \
             "interpreter support; modeled/total counts registered gem " \
             "classes against vocabulary entries. Level 1 includes core " \
             "operators and predefined names from the PLRM section 8.1 " \
             "operator summary. The Level 2/3 vocabulary " \
             "includes the operators listed in " \
             "https://www.adobe.com/jp/print/postscript/pdfs/PLRM.pdf[PLRM " \
             "3rd edition, Appendix A.1 and A.2], including compatibility " \
             "aliases and Level 3 ProcSet operators (which require their " \
             "respective resource)."
  TABLE_HEADER = <<~ADOC
    [cols="2,3,1,1,5",options="header"]
    |===
    |Operator |Categories |Level |Source |Gem class
  ADOC

  class << self
    def render
      Eikogram::Postscript::Model::Operators.load_all!
      rows = keywords.map { |keyword| row(keyword) }.join("\n")
      [
        "= PostScript operator inventory", "", INTRO, "", TABLE_HEADER,
        rows, "|===", "", COVERAGE, "", totals_line, ""
      ].join("\n")
    end

    # The prose totals line of docs/operators.adoc, built from the same
    # counters as data/coverage.yml so the two cannot disagree.
    def totals_line(counts = counters)
      levels = counts["levels"].map do |key, tally|
        "#{level_label(key)}: #{tally['modeled']}/#{tally['total']}"
      end
      "#{counts['total']} operators; #{counts['modeled']} with a gem class; " \
        "#{counts['unknown']} represented as UnknownOperator. " \
        "By introduction level (modeled/total): #{levels.join(', ')}."
    end

    def write(path = DOC)
      File.write(path, render)
    end

    # Counters for the current gem version: overall and per introduction level.
    def counters
      Eikogram::Postscript::Model::Operators.load_all!
      tally(keywords).merge("levels" => level_tallies)
    end

    # YAML keyed by gem version; entries for earlier versions are kept.
    def render_coverage(path = COVERAGE_DATA)
      existing = File.file?(path) ? YAML.safe_load_file(path) : nil
      history = existing.is_a?(Hash) ? existing : {}
      data = history.merge(Eikogram::Postscript::VERSION => counters)
      COVERAGE_HEADER + YAML.dump(data).delete_prefix("---\n")
    end

    def write_coverage(path = COVERAGE_DATA)
      File.write(path, render_coverage(path))
    end

    private

    def tally(names)
      modeled = modeled_count(names)
      { "total" => names.size, "modeled" => modeled,
        "unknown" => names.size - modeled }
    end

    def level_tallies
      groups = keywords.group_by do |keyword|
        Eikogram::Postscript::Model::Vocabulary.entry(keyword).level
      end
      levels = [1, 2, 3]
      levels << nil if groups.key?(nil)
      levels.to_h do |level|
        [level ? "level_#{level}" : "unknown_level",
         tally(groups.fetch(level, []))]
      end
    end

    def keywords
      Eikogram::Postscript::Model::Vocabulary.keywords
    end

    def row(keyword)
      entry = Eikogram::Postscript::Model::Vocabulary.entry(keyword)
      cells = [
        "`+#{keyword.gsub('|') { '\\|' }}+`", categories(entry),
        entry.level || "-", entry.source.to_s, gem_class(keyword)
      ]
      "|#{cells.join(' |')}"
    end

    def categories(entry)
      entry.categories.empty? ? "-" : entry.categories.join(", ")
    end

    def gem_class(keyword)
      klass = Eikogram::Postscript::Model::Operators[keyword]
      "`#{klass ? klass.name : 'UnknownOperator'}`"
    end

    def modeled_count(names)
      names.count { |keyword| Eikogram::Postscript::Model::Operators[keyword] }
    end

    def level_label(key)
      key == "unknown_level" ? "unknown" : key.tr("_", " ")
    end
  end
end
