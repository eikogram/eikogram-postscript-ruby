# frozen_string_literal: true

require "yaml"

module Eikogram
  module Postscript
    module Model
      # The PostScript operator vocabulary. data/guide_operators.yml is
      # generated from the PostScript Language Guide;
      # data/operator_overrides.yml
      # supplies levels and categories the Guide lacks, each with a reason.
      # Per operator, an override's fields replace the Guide's, and operators
      # listed only in the overrides are included.
      module Vocabulary
        # The packaged data files, frozen so that they are shareable: an
        # unfrozen constant is unreadable from a worker Ractor.
        GUIDE = File.expand_path("../../../../data/guide_operators.yml",
                                 __dir__).freeze
        OVERRIDES = File.expand_path("../../../../data/operator_overrides.yml",
                                     __dir__).freeze

        Entry = Struct.new(:keyword, :categories, :level, :source,
                           keyword_init: true)

        # The vocabulary as it is shared: entries by keyword, and the sorted
        # keyword list.
        Table = Struct.new(:by_keyword, :keywords, keyword_init: true)

        class << self
          def entry(keyword)
            table.by_keyword[keyword]
          end

          def level(keyword)
            entry(keyword)&.level
          end

          def keywords
            table.keywords
          end

          private

          # GLOBAL READ-ONLY: built once from the packaged data files, then
          # deep-frozen (Ractor.make_shareable) and shared with every Ractor
          # through @table.
          #
          # Only the main Ractor can set a class ivar, so a worker Ractor that
          # needs the vocabulary before the main Ractor built it keeps an
          # equally frozen copy in its own context (CONTEXT): same content,
          # never shared.
          def table
            table = @table
            return table if table
            return context_table unless Eikogram::Postscript.main_ractor?

            @table = build_table
          end

          def context_table
            context = Eikogram::Postscript.context
            context.vocabulary_table ||= build_table
          end

          def build_table
            entries = Ractor.make_shareable(load_entries)
            Ractor.make_shareable(
              Table.new(by_keyword: entries, keywords: entries.keys.sort),
            )
          end

          def load_entries
            guide = operators(GUIDE)
            overrides = operators(OVERRIDES)
            merged = guide.merge(overrides) do |_keyword, original, override|
              original.merge(override)
            end
            merged.each_with_object({}) do |(keyword, fields), result|
              source = overrides.key?(keyword) ? :override : :guide
              result[keyword] = build_entry(keyword, fields, source)
            end.freeze
          end

          # Not YAML.safe_load_file: it needs Psych 3.3.2, and Ruby 3.0
          # ships Psych 3.3.0.
          def operators(path)
            File.open(path) { |file| YAML.safe_load(file) }.fetch("operators")
          end

          def build_entry(keyword, fields, source)
            Entry.new(
              keyword: keyword.freeze,
              categories: Array(fields["categories"]).map(&:freeze).freeze,
              level: fields["level"],
              source: source,
            ).freeze
          end
        end
      end
    end
  end
end
