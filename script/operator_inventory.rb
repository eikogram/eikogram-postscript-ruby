# frozen_string_literal: true

require_relative "../lib/eikogram/postscript"

# Generates the operator inventory from the vocabulary and class registry.
module OperatorInventory
  DOC = File.expand_path("../docs/operators.adoc", __dir__)
  INTRO = "This page is generated; do not edit. Regenerate with " \
          "`bundle exec rake vocabulary:doc`. It is built from " \
          "`data/guide_operators.yml` (PostScript Language Guide) and " \
          "`data/operator_overrides.yml`, and lists each operator with " \
          "the gem class that models it or `UnknownOperator` when no class " \
          "is registered (the parser then yields " \
          "`Eikogram::Postscript::Model::UnknownOperator`)."
  COVERAGE = "Coverage is grouped by introduction level, not cumulative " \
             "interpreter support; modeled/total counts registered gem " \
             "classes against vocabulary entries. The Level 2/3 vocabulary " \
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

    def totals_line
      Eikogram::Postscript::Model::Operators.load_all!
      modeled = modeled_count
      "#{keywords.size} operators; #{modeled} with a gem class; " \
        "#{keywords.size - modeled} represented as UnknownOperator. " \
        "By introduction level (modeled/total): #{level_counts.join(', ')}."
    end

    def write(path = DOC)
      File.write(path, render)
    end

    private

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

    def modeled_count(names = keywords)
      names.count { |keyword| Eikogram::Postscript::Model::Operators[keyword] }
    end

    def level_counts
      groups = keywords.group_by do |keyword|
        Eikogram::Postscript::Model::Vocabulary.entry(keyword).level
      end
      levels = [1, 2, 3]
      levels << nil if groups.key?(nil)
      levels.map do |level|
        names = groups.fetch(level, [])
        label = level ? "level #{level}" : "unknown"
        "#{label}: #{modeled_count(names)}/#{names.size}"
      end
    end
  end
end
