# frozen_string_literal: true

module Eikogram
  module Postscript
    # Source checks shared by Program and FontInventory. A typed operator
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

      def adjacent_operands?(node, nodes, index)
        if node.is_a?(Model::Operators::Font::Findfont)
          return adjacent?(nodes, index, node.name)
        end

        adjacent?(nodes, index, *node.operand_values)
      end

      def direct_reference?(node, nodes, index)
        return false unless adjacent_operands?(node, nodes, index)

        case node
        when Model::Operators::Font::Selectfont then font_scale?(node.scale)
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
        end
      end

      # Match /key /category findresource as one written operand.
      def lookup_key(nodes, index, category)
        return if index < 2

        lookup = nodes[index]
        return unless lookup.is_a?(Model::Operators::Resource::Findresource)
        return unless literal_name(lookup.category) == category
        return unless adjacent_operands?(lookup, nodes, index)

        lookup.key if literal_name(lookup.key)
      end

      def composite_names(node, nodes, index)
        return unless adjacent?(nodes, index, node.cid_fonts)

        cmap, start = composite_cmap(node, nodes, index)
        return unless cmap

        name = node.name if adjacent?(nodes, start, node.name)
        [name, cmap]
      end

      def composite_cmap(node, nodes, index)
        if adjacent?(nodes, index - 1, node.cmap)
          [node.cmap, index - 2]
        else
          [lookup_key(nodes, index - 2, "CMap"), index - 4]
        end
      end

      # Each descendant must be a name, a string, or a complete CIDFont lookup.
      def descendant_operands(array)
        return unless array.is_a?(Model::Literals::ArrayLiteral)

        children = []
        index = 0
        while index < array.length
          key = lookup_key(array, index + 2, "CIDFont")
          child = key || array[index]
          return unless literal_name(child)

          children << child
          index += key ? 3 : 1
        end
        children
      end
    end
  end
end
