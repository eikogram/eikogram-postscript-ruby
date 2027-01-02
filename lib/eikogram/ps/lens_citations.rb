# frozen_string_literal: true

begin
  require "lens_core"
rescue LoadError => e
  raise Eikogram::Ps::Error,
        "The PostScript conformance lens requires lens_core and Ruby >= " \
        "3.1: #{e.message}"
end

require "eikogram/ps/model/vocabulary"
require "eikogram/ps/version"

module Eikogram
  module Ps
    # Explicitly require this optional integration when LensCore is available.
    module LensCitations
      PLRM_URI = "https://www.adobe.com/products/postscript/pdfs/PLRM.pdf"
      # Guide page titles are operator keywords, but filenames can differ.
      GUIDE_SLUGS = { "index" => "psindex" }.freeze

      class << self
        def profile(level)
          unless level.is_a?(Integer) && (1..3).cover?(level)
            raise ArgumentError, "level must be 1, 2 or 3, got #{level.inspect}"
          end

          citation = LensCore::Citation.new(
            uri: PLRM_URI, label: "PLRM 3rd ed.: LanguageLevel #{level}",
          )
          [citation].freeze
        end

        def entry(vocabulary_entry)
          uri, title = entry_source(vocabulary_entry)
          LensCore::Citation.new(
            uri: uri,
            label: "#{title}: #{vocabulary_entry.keyword}, " \
                   "LanguageLevel #{vocabulary_entry.level}",
          )
        end

        private

        def entry_source(entry)
          case entry.source
          when :plrm
            [PLRM_URI, "PLRM 3rd ed."]
          when :guide
            [guide_uri(entry.keyword), "PostScript Language Guide"]
          when :override
            [override_uri, override_reason(entry.keyword)]
          end
        end

        def override_uri
          "https://github.com/eikogram/eikogram-ps-ruby/blob/" \
            "v#{VERSION}/data/operator_overrides.yml"
        end

        def override_reason(keyword)
          File.open(Model::Vocabulary::OVERRIDES) do |file|
            operators = YAML.safe_load(file).fetch("operators")
            operators.fetch(keyword).fetch("reason")
          end
        end

        def guide_uri(keyword)
          metadata = File.open(Model::Vocabulary::GUIDE) do |file|
            YAML.safe_load(file).fetch("guide")
          end
          slug = GUIDE_SLUGS.fetch(keyword, keyword)
          "https://github.com/#{metadata.fetch('repository')}/blob/" \
            "#{metadata.fetch('commit')}/docs/commands/references/#{slug}.adoc"
        end
      end
    end
  end
end
