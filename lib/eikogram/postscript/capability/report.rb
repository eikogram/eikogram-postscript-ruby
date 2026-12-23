# frozen_string_literal: true

module Eikogram
  module Postscript
    class Capability
      # What one program loses when converted to a target, operator by
      # operator, from the capability ledger.
      #
      #   report = Eikogram::Postscript::Capability::Report.call(
      #     program, target: :svg
      #   )
      #   report.entries.first.to_h
      #   # => {keyword: "arc", count: 2, status: "approximate",
      #   #     reason: "...", source: "..."}
      #   report.totals
      #   # => {"dropped" => 1, "approximate" => 2, "full" => 9,
      #   #     "unknown" => 0}
      #
      # One entry per keyword, sorted by keyword, counting every operator in
      # the program body and in the procedures, arrays and dictionaries it
      # contains. A user procedure call (Model::InvokeProcedure) is not an
      # operator and is not counted; its body is counted where it is
      # defined. Likewise an UnknownOperator whose keyword the program binds
      # itself (/w 10 def, /p {...} bind def, /x 1 store, << /k ... >>) is a
      # call to a user definition, wherever it appears, and is not counted.
      # A name only mentioned as a literal (/setpagedevice where, /x load)
      # is not a binding, and a keyword the ledger lists under operators
      # always counts.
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

        # count is the entry's occurrence count; Enumerable#count on an
        # entry is not used.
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
          counts = tally(program, ledger)
          @entries = counts.sort.map do |(keyword, unknown), count|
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

        # Counts by [keyword, unknown?]; a keyword is registered or not, so
        # it appears once. An unknown keyword the program binds itself (see
        # bound_names) is a user definition and is left out, unless the
        # ledger lists it as an operator.
        def tally(program, ledger)
          counts = Hash.new(0)
          each_sequence(program) do |nodes|
            nodes.grep(Model::Operator).each do |node|
              next if node.is_a?(Model::InvokeProcedure)

              counts[[node.keyword, node.is_a?(Model::UnknownOperator)]] += 1
            end
          end
          bound = program_bound_names(program)
          counts.reject { |key, _| user_name?(key, bound, ledger) }
        end

        # Every name the program binds, as a lookup hash.
        def program_bound_names(program)
          bound = {}
          each_sequence(program) do |nodes|
            bound_names(nodes).each { |name| bound[name] = true }
          end
          bound
        end

        def user_name?((name, unknown), bound, ledger)
          unknown && bound.key?(name) &&
            !ledger.lookup(name, target)
        end

        BINDERS = [Model::Operators::Dictionary::Def,
                   Model::Operators::Dictionary::Store].freeze
        private_constant :BINDERS

        # Names one sequence binds: each def or store binds its literal name
        # key, or, when parsing could not resolve the key (/x exch def, or a
        # value made by an unknown operator), the last literal name before
        # it since the previous binding. Dictionary literal keys are bound
        # too. A name that is only mentioned (/x where, /x load) is not
        # bound.
        def bound_names(nodes)
          candidate = nil
          nodes.flat_map do |node|
            if BINDERS.include?(node.class)
              name = literal_name(node.key) || candidate
              candidate = nil
              [name]
            else
              candidate = literal_name(node) || candidate
              node.is_a?(Model::Literals::Dictionary) ? dict_keys(node) : []
            end
          end.compact
        end

        def literal_name(node)
          node.value if node.is_a?(Model::Literals::Name) && node.literal?
        end

        def dict_keys(dict)
          dict.entries.keys.map(&:to_s)
        end

        # Yields the program body and every procedure body, array and
        # dictionary it contains, as node lists. A user procedure call
        # (InvokeProcedure) is not descended: its body is walked where it is
        # defined.
        def each_sequence(program)
          pending = [program.body]
          until pending.empty?
            nodes = pending.shift
            yield nodes
            nodes.each do |node|
              inner = children(node)
              pending << inner unless inner.empty?
            end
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
          result = ledger.lookup(keyword, target)
          if unknown
            result ||= ledger.lookup(UNKNOWN_OPERATOR, target,
                                     group: :features)
          end
          result ||= { "status" => UNKNOWN, "reason" => UNLISTED }
          Entry.new(keyword: -keyword, count: count, status: result["status"],
                    reason: result["reason"], source: result["source"]).freeze
        end
      end
    end
  end
end
