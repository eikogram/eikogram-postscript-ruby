# frozen_string_literal: true

require "yaml"

module Eikogram
  module Postscript
    # PostScript -> SVG and raster conversion coverage, by operator keyword
    # or by feature name, from capability/ledger.yml. Same shape as
    # Emf::Capability in emf-ruby.
    #
    #   Eikogram::Postscript::Capability.lookup(:eofill, :svg)
    #   # => {"status" => "approximate", "reason" => "...", "source" => "..."}
    #   Eikogram::Postscript::Capability.lookup(:multiple_pages, :raster,
    #                                           group: :features)
    #
    # A name the ledger does not list looks up as nil. Loading validates the
    # whole ledger and raises ArgumentError on the first bad entry, or when
    # a vocabulary keyword (Model::Vocabulary.keywords) has no operators
    # entry.
    #
    # GLOBAL READ-ONLY: the loaded ledger is deep-frozen with
    # Ractor.make_shareable, so every Ractor can read it.
    class Capability
      PATH = File.expand_path("capability/ledger.yml", __dir__).freeze
      GROUPS = %w[operators features].freeze
      TARGETS = %w[svg raster].freeze
      STATUSES = %w[dropped approximate full].freeze
      RESULT_KEYS = %w[status reason source].freeze

      autoload :Report, "eikogram/postscript/capability/report"

      # Not YAML.safe_load_file: it needs Psych 3.3.2, and Ruby 3.0 ships
      # Psych 3.3.0.
      def self.load(path = PATH)
        source = File.read(path, encoding: "bom|utf-8")
        data = YAML.safe_load(source, permitted_classes: [], aliases: false)
        new(data).tap(&:validate_vocabulary)
      rescue Psych::Exception => e
        raise ArgumentError, "invalid capability ledger: #{e.message}"
      end

      # The shipped ledger: the one shareable object this Ractor and every
      # other Ractor read (see DEFAULT at the end of this class).
      #
      # GLOBAL READ-ONLY: the ledger is read-only data, so it is built once
      # when the class loads — eagerly, not on first use — deep-frozen with
      # Ractor.make_shareable. A lazy class ivar memo here would raise
      # Ractor::IsolationError in a worker Ractor.
      def self.default
        DEFAULT
      end

      def self.lookup(name, target, group: :operators)
        default.lookup(name, target, group: group)
      end

      def initialize(data)
        @entries = data.fetch("entries", nil) if data.is_a?(Hash)
        unless keys?(@entries, GROUPS)
          raise ArgumentError,
                "capability ledger must contain #{GROUPS.join(', ')} entries"
        end

        @entries.each { |group, entries| validate_group(group, entries) }
        Ractor.make_shareable(self)
      end
      private_class_method :new

      def lookup(name, target, group: :operators)
        @entries.fetch(group.to_s).dig(name.to_s, target.to_s)
      end

      # Raises ArgumentError naming the vocabulary keywords that have no
      # operators entry.
      def validate_vocabulary(keywords = Model::Vocabulary.keywords)
        missing = keywords - @entries.fetch("operators").keys
        return if missing.empty?

        raise ArgumentError, "operators: no svg and raster entries for " \
                             "#{missing.join(', ')}"
      end

      # Listed names of +group+, sorted.
      def names(group)
        @entries.fetch(group.to_s).keys.sort
      end

      private

      def validate_group(group, entries)
        unless entries.is_a?(Hash) && !entries.empty?
          raise ArgumentError, "#{group}: expected a nonempty mapping"
        end

        entries.each do |name, entry|
          validate_entry("#{group}.#{name}", name, entry)
        end
      end

      def validate_entry(label, name, entry)
        unless text?(name) && keys?(entry, TARGETS)
          raise ArgumentError, "#{label}: expected svg and raster targets"
        end

        entry.each do |target, result|
          validate_result("#{label}.#{target}", result)
        end
        validate_raster(label, entry.fetch("svg"), entry.fetch("raster"))
      end

      def validate_result(label, result)
        return if result?(result)

        raise ArgumentError,
              "#{label}: expected a valid status and nonempty reason"
      end

      def result?(result)
        result.is_a?(Hash) && (result.keys - RESULT_KEYS).empty? &&
          STATUSES.include?(result["status"]) && text?(result["reason"]) &&
          (!result.key?("source") || text?(result["source"]))
      end

      def keys?(hash, expected)
        hash.is_a?(Hash) && hash.keys.sort_by(&:to_s) == expected.sort
      end

      # Rasterizing the SVG cannot recover what the SVG lost, and a
      # raster-only loss must cite its evidence.
      def validate_raster(label, svg, raster)
        svg_rank = STATUSES.index(svg.fetch("status"))
        raster_rank = STATUSES.index(raster.fetch("status"))
        if raster_rank > svg_rank
          raise ArgumentError, "#{label}: raster cannot improve SVG status"
        end
        return if raster_rank == svg_rank || raster.key?("source")

        raise ArgumentError, "#{label}: raster downgrade requires a source"
      end

      def text?(value)
        value.is_a?(String) && !value.strip.empty?
      end

      # The shipped ledger, built once when this class has finished loading
      # (loading needs +initialize+ and the validators above).
      #
      # GLOBAL READ-ONLY: read by every Ractor through +default+. A constant
      # ignores the +private+ modifier above, which is what the cop below
      # warns about.
      # rubocop:disable-next Lint/UselessConstantScoping
      DEFAULT = Ractor.make_shareable(load)
    end
  end
end
