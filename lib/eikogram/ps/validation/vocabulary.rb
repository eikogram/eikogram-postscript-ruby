# frozen_string_literal: true

module Eikogram
  module Ps
    module Validation
      # Finds names absent from the vocabulary and the program's def bindings.
      # This is a static check: bindings anywhere in the body are considered,
      # without simulating execution or dictionary scope.
      module Vocabulary
        class << self
          def unknown_names(program)
            names = []
            each_finding(program) do |node, entry|
              names << node.keyword unless entry
            end
            names.freeze
          end

          # Report every unmodelled occurrence, but only the first use of
          # each unbound name outside the vocabulary.
          def each_finding(program)
            operators = []
            excluded = {}
            program.body.each { |node| walk(node, operators, excluded) }
            operators.each do |node|
              entry = Model::Vocabulary.entry(node.keyword)
              unless entry
                next if excluded.key?(node.keyword)

                excluded[node.keyword] = true
              end
              yield node, entry
            end
          end

          private

          def walk(node, operators, bindings)
            case node
            when Model::UnknownOperator
              operators << node
            when Model::Operators::Dictionary::Def
              key = node.key
              bindings[key.value] = true if key.is_a?(Model::Literals::Name)
            else
              children(node).each { |child| walk(child, operators, bindings) }
            end
          end

          def children(node)
            case node
            when Model::Literals::Procedure then node.body
            when Model::Literals::ArrayLiteral, Model::Literals::Dictionary
              node.elements
            else []
            end
          end
        end
      end
    end
  end
end
