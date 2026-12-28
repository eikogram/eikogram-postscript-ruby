# frozen_string_literal: true

module Eikogram
  module Postscript
    # Resolve font definition operands from a single stored sequence.
    class FontDefinitions
      Definition = Struct.new(:name, :operand, :copied?)

      def self.by_sequence
        Hash.new do |sequences, nodes|
          sequences[nodes] = new(nodes)
        end.compare_by_identity
      end

      # A name without a visible definition has no parse-time slot. Keep
      # slots already supplied by bound names and multi-token lookups.
      def self.composite_at(nodes, index)
        node = nodes[index]
        return node if index < 3

        values = node.operand_values
        missing_descendants = missing_lookup?(nodes[index - 1], values)
        missing_cmap = missing_lookup?(nodes[index - 2], values)
        return node unless missing_descendants || missing_cmap

        descendants = values.pop unless missing_descendants
        cmap = values.pop unless missing_cmap
        Model::Operators::Font::Composefont.new(
          name: values.pop, cmap: cmap, cid_fonts: descendants,
        )
      end

      def self.missing_lookup?(operand, values)
        operand.is_a?(Model::UnknownOperator) && !values.include?(operand)
      end
      private_class_method :missing_lookup?

      def initialize(nodes)
        @nodes = nodes
      end

      def at(index)
        node = @nodes[index]
        return Definition.new(*node.operand_values) if index < 2

        case @nodes[index - 1]
        when Model::Operators::Stack::Exch
          exchanged(index)
        when Model::Operators::Dictionary::End, Model::UnknownOperator
          definition = dictionary(index - 1)
          definition.name ||= node.name
          definition
        else
          Definition.new(*node.operand_values)
        end
      end

      private

      def exchanged(index)
        definition = index >= 3 ? dictionary(index - 3) : Definition.new
        definition.name = @nodes[index - 2]
        definition
      end

      def dictionary(index)
        operand = @nodes[index]
        if operand.is_a?(Model::Operators::Dictionary::End)
          start = scope_starts[index]
          return Definition.new(nil, operand) unless start

          prefix(operand, start - 1, forall: populated_by_forall?(start))
        elsif keyword_at(index) == "copy"
          prefix(operand, index)
        else
          Definition.new(preceding(index), operand)
        end
      end

      # The key precedes a fresh dictionary's size or a copied font's source.
      def prefix(operand, index, forall: false)
        keyword = keyword_at(index)
        index -= 1 if %w[dup copy].include?(keyword)
        return Definition.new(nil, operand) unless keyword_at(index) == "dict"

        source = source_font_index(index - 1) if keyword == "copy" || forall
        Definition.new(preceding(source || index, 2), operand, !source.nil?)
      end

      def preceding(index, offset = 1)
        @nodes[index - offset] if index >= offset
      end

      # Match nested scopes once, only for sequences using end definefont.
      def scope_starts
        @scope_starts ||= begin
          starts = {}
          stack = []
          @nodes.each_with_index do |node, index|
            case node
            when Model::Operators::Dictionary::Begin then stack << index
            when Model::Operators::Dictionary::End
              starts[index] = stack.pop
            end
          end
          starts
        end
      end

      def populated_by_forall?(start)
        @nodes[start + 1].is_a?(Model::Literals::Procedure) &&
          keyword_at(start + 2) == "forall"
      end

      def source_font_index(index)
        # The destination may reserve extra slots with length N add.
        if keyword_at(index) == "add" &&
            @nodes[index - 1].is_a?(Model::Literals::Number)
          index -= 2
        end
        return unless keyword_at(index) == "length" &&
          keyword_at(index - 1) == "dup" &&
          keyword_at(index - 2) == "findfont"

        index - 2
      end

      def keyword_at(index)
        node = @nodes[index] if index >= 0
        node.keyword if node.respond_to?(:keyword)
      end
    end
  end
end
