# frozen_string_literal: true

require "set"

module Postscript
  class Capability
    # What one program loses when converted to a target, operator by
    # operator, from the capability ledger.
    #
    #   report = Postscript::Capability::Report.call(program, target: :svg)
    #   report.entries.first.to_h
    #   # => {keyword: "arc", count: 2, status: "approximate", reason: "...",
    #   #     source: "..."}
    #   report.totals
    #   # => {"dropped" => 1, "approximate" => 2, "full" => 9, "unknown" => 0}
    #
    # One entry per keyword, sorted by keyword, counting every operator in
    # the program body and in the procedures, arrays and dictionaries it
    # contains. A user procedure call (Model::InvokeProcedure) is not an
    # operator and is not counted; its body is counted where it is defined.
    # Likewise an UnknownOperator whose keyword the program also writes as
    # a literal name (/w 10 def, /p {...} bind def, << /k ... >>) is a call
    # to a user definition, wherever it appears, and is not counted.
    #
    # An UnknownOperator keyword takes its operators entry when the ledger
    # lists one, otherwise the "unknown_operator" feature. A registered
    # operator the ledger does not list has status "unknown" and reason
    # UNLISTED; it never raises. Entries, totals and the report are frozen.
    #
    # #to_h has a stable key order for JSON or YAML output:
    #   target, totals, entries
    # totals counts operator occurrences per status, keys in STATUSES order
    # (zero counts included); each entry is
    #   keyword, count, status, reason, source
    class Report
      UNKNOWN = "unknown"
      STATUSES = [*Capability::STATUSES, UNKNOWN].freeze
      UNLISTED = "The capability ledger has no entry for this operator."
      UNKNOWN_OPERATOR = "unknown_operator"

      # count is the entry's occurrence count; Enumerable#count on an entry
      # is not used.
      Entry = Struct.new(:keyword, :count, :status, :reason, :source, # rubocop:disable Lint/StructNewOverride
                         keyword_init: true)

      def self.call(program, target:, ledger: Capability.default)
        new(program, target.to_s, ledger)
      end

      attr_reader :target, :entries, :totals

      def initialize(program, target, ledger)
        unless TARGETS.include?(target)
          raise ArgumentError, "unknown target #{target.inspect}; " \
                               "expected #{TARGETS.join(' or ')}"
        end

        @target = target.dup.freeze
        @entries = tally(program).sort.map do |(keyword, unknown), count|
          entry(ledger, keyword, unknown, count)
        end.freeze
        @totals = sum_totals(@entries)
        freeze
      end
      private_class_method :new

      def to_h
        { target: target, totals: totals.dup, entries: entries.map(&:to_h) }
      end

      private

      def sum_totals(entries)
        totals = STATUSES.to_h { |status| [status, 0] }
        entries.each { |item| totals[item.status] += item.count }
        totals.freeze
      end

      # Counts by [keyword, unknown?]; a keyword is registered or not, so it
      # appears once. Unknown keywords the program names as a literal
      # (/name or a dictionary literal key) are user definitions, not
      # operators, and are left out.
      def tally(program)
        counts = Hash.new(0)
        defined = Set.new
        walk(program) do |node|
          if node.is_a?(Model::Operator)
            counts[[node.keyword, node.is_a?(Model::UnknownOperator)]] += 1
          else
            defined.merge(literal_names(node))
          end
        end
        counts.reject { |(name, unknown), _| unknown && defined.include?(name) }
      end

      def literal_names(node)
        case node
        when Model::Literals::Name then node.literal? ? [node.value] : []
        when Model::Literals::Dictionary then node.entries.keys.map(&:to_s)
        else []
        end
      end

      # Yields every node of the body and of the procedures, arrays and
      # dictionaries it contains. A user procedure call (InvokeProcedure)
      # is skipped: its body is walked where it is defined.
      def walk(program)
        pending = program.body.reverse
        until pending.empty?
          node = pending.pop
          next if node.is_a?(Model::InvokeProcedure)

          yield node
          pending.concat(children(node).reverse)
        end
      end

      def children(node)
        case node
        when Model::Literals::Procedure then node.body
        when Model::Literals::ArrayLiteral then node.elements
        when Model::Literals::Dictionary then node.entries.to_a.flatten(1)
        else []
        end
      end

      def entry(ledger, keyword, unknown, count)
        result = ledger.lookup(:operators, keyword, target)
        result ||= ledger.lookup(:features, UNKNOWN_OPERATOR, target) if unknown
        result ||= { "status" => UNKNOWN, "reason" => UNLISTED }
        Entry.new(keyword: -keyword, count: count, status: result["status"],
                  reason: result["reason"], source: result["source"]).freeze
      end
    end
  end
end
