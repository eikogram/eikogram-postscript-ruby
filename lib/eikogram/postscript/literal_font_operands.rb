# frozen_string_literal: true

module Eikogram
  module Postscript
    # Source checks for Program#font_resources. A typed operator
    # can hold an earlier literal across an intervening instruction, so
    # require the very same objects at the adjacent source positions.
    module LiteralFontOperands
      private

      def adjacent?(nodes, index, *operands)
        start = index - operands.length
        start >= 0 && operands.each_with_index.all? do |operand, offset|
          operand.equal?(nodes[start + offset])
        end
      end

      def direct_reference?(node, nodes, index)
        if node.is_a?(Model::Operators::Font::Findfont)
          return adjacent?(nodes, index, node.name)
        end

        adjacent?(nodes, index, *node.operand_values) &&
          literal_arguments?(node)
      end

      def literal_arguments?(node)
        case node
        when Model::Operators::Font::Selectfont then font_scale?(node.scale)
        when Model::Operators::Font::Definefont
          node.font.is_a?(Model::Literals::Dictionary)
        when Model::Operators::Resource::Defineresource
          node.instance.is_a?(Model::Literals::Dictionary)
        else true
        end
      end

      def font_scale?(node)
        node.is_a?(Model::Literals::Number) ||
          (node.is_a?(Model::Literals::ArrayLiteral) &&
            node.all?(Model::Literals::Number))
      end

      def literal_name(node)
        case node
        when Model::Literals::Name then node.value if node.literal?
        when Model::Literals::StringLiteral then node.value
        when Model::Literals::HexLiteral then node.bytes
        end
      end

      def descendant_names(node)
        return unless node.is_a?(Model::Literals::ArrayLiteral)

        names = node.map { |child| literal_name(child) }
        names if names.all?
      end
    end
  end
end
