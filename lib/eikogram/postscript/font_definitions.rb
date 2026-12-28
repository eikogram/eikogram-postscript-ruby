# frozen_string_literal: true

module Eikogram
  module Postscript
    # Resolve font definition operands from a single stored sequence. A bare
    # dictionary name pushes no parse-time value, and exch obscures both.
    class FontDefinitions
      Definition = Struct.new(:name, :operand, :copied?)

      # A bare name pushes no parse-time value. Fill only the other slots
      # from the typed operands so a multi-token lookup still counts as one.
      def self.composite_at(nodes, index)
        node = nodes[index]
        return node if index < 3

        values = node.operand_values
        bound_cmap = nodes[index - 2].is_a?(Model::UnknownOperator)
        case nodes[index - 1]
        when Model::UnknownOperator
          cmap = values.pop unless bound_cmap
        when Model::Literals::ArrayLiteral
          return node unless bound_cmap

          descendants = values.pop
        else
          # A computed array may span several tokens, so the preceding
          # token cannot reliably identify the CMap.
          return node
        end
        Model::Operators::Font::Composefont.new(
          name: values.pop, cmap: cmap, cid_fonts: descendants,
        )
      end

      def initialize(nodes, parent: nil)
        @nodes = nodes
        @parent = parent
        @scopes = [{}]
        @operands = []
        @recover = false
      end

      def child(nodes)
        self.class.new(nodes, parent: self)
      end

      # Visit in source order. Both readers use the recovered operands
      # without changing any of the stored operators.
      def reference_at(index)
        node = @nodes[index]
        case node
        when Model::Program::DSCMarker then node
        when Model::Operator
          return reserve_lookup(node) if bound_value?(node.keyword)

          track_operator(node, index)
        else
          @operands << node
          node
        end
      end

      def bound_value?(keyword)
        @scopes.reverse_each do |scope|
          return scope[keyword] if scope.key?(keyword)
        end
        @parent&.bound_value?(keyword)
      end

      def at(index, node)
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

      # Only a known value binding supplies a single operand. Untyped
      # operators such as copy have unknown stack effects and invalidate
      # recovery, leaving the parser's stored operands authoritative.
      def reserve_lookup(node)
        @recover = true
        @operands << nil
        node if node.is_a?(Model::UnknownOperator)
      end

      # Keep the stack effect of every font lookup and definition, including
      # the result a following pop will discard.
      def track_operator(node, index)
        case node
        when Model::Operators::Font::Selectfont, Model::Operators::Font::Findfont,
             Model::Operators::Font::Definefont, Model::Operators::Font::Composefont,
             Model::Operators::Font::Defineresource, Model::Operators::Font::Findresource
          return consume_reference(node, index)
        when Model::Operators::Stack::Dup
          # The parser represents both copies as computed values, even
          # when the original operand was a literal name.
          @recover = true
          @operands << @operands.last
        when Model::Operators::Stack::Pop, Model::Operators::Font::Setfont
          @operands.pop
        else
          track_computation(node, index)
          update_scope(node)
        end
        node
      end

      # Keep the literal count until astore consumes it and the preceding
      # N values as a single descendant array.
      def track_computation(node, index)
        return if node.keyword == "array" &&
          @nodes[index + 1].is_a?(Model::Operators::Container::Astore)

        if node.is_a?(Model::Operators::Container::Astore) &&
            keyword_at(index - 1) == "array"
          store_array
        else
          track_result(node.class)
        end
      end

      def store_array
        size = @operands.last
        unless size.is_a?(Model::Literals::Number) && size.integer? &&
            size.value.between?(0, @operands.size - 1)
          return reset_operands
        end

        @operands.pop
        @operands << @operands.pop(size.value)
        @recover = true
      end

      # An expression such as size 2 mul leaves one computed value above
      # the literal font name. Its value is immaterial to font discovery.
      def track_result(type)
        return reset_operands unless type.consumes && type.produces == 1

        @operands.pop(type.consumes)
        @operands << nil
      end

      def reset_operands
        @operands.clear
        @recover = false
      end

      def consume_reference(node, index)
        type = node.class
        if @recover && @operands.size >= type.consumes
          node = type.from_operands(@operands)
        else
          @operands.pop(type.consumes)
          if node.is_a?(Model::Operators::Font::Composefont)
            node = self.class.composite_at(@nodes, index)
          end
        end
        type.produces.times { @operands << nil }
        node
      end

      def update_scope(node)
        case node
        when Model::Operators::Dictionary::Begin then @scopes << {}
        when Model::Operators::Dictionary::End
          @scopes.pop if @scopes.size > 1
        when Model::Operators::Dictionary::Def
          return unless node.key.is_a?(Model::Literals::Name)

          @scopes.last[node.key.value] = !node.value.is_a?(Model::Literals::Procedure)
        end
      end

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
