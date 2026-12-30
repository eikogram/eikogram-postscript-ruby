# frozen_string_literal: true

module Eikogram
  module Postscript
    module Source
      # Any local definition of StartData shadows the counted file reader.
      # Follow static dictionary definitions only when a call is encountered.
      # The lexer needs to know whether to consume bytes, and the builder
      # needs the corresponding procedure node. Both walk the same scopes.
      class StartDataBindings
        def initialize
          @index = 0
          @scopes = [{}]
          @operands = []
          @depth = 0
        end

        def resolve(items, limit)
          while @index < limit
            item = items[@index]
            item.is_a?(Model::Token) ? visit_token(item) : visit_node(item)
            @index += 1
          end
          @value = lookup("StartData", :reader)
        end

        # A nil value represents an operand we don't evaluate, such as a
        # number. It still defines the name in the current dictionary.
        def reader?
          @value == :reader
        end

        private

        def visit_node(item)
          case item
          when Model::Program::DSCMarker then nil
          when Model::Operator then operator(item.keyword)
          when Model::Literals::Name then @operands << item.value
          when Model::Literals::Dictionary then @operands << item.entries.dup
          when Model::Literals::Procedure then @operands << item
          else @operands << nil
          end
        end

        # A procedure or array occupies one slot. Its contents cannot
        # introduce definitions in the surrounding dictionary.
        def visit_token(token)
          case token.type
          when :proc_open, :array_open
            value = :procedure if token.type == :proc_open
            @operands << value if @depth.zero?
            @depth += 1
          when :proc_close, :array_close
            @depth = [@depth - 1, 0].max
          else
            visit_operand(token) if @depth.zero?
          end
        end

        def visit_operand(token)
          case token.type
          when :dsc then nil
          when :operator then operator(token.value)
          when :name then @operands << token.value
          when :dict_open then @operands << :mark
          when :dict_close then close_dictionary
          else @operands << nil
          end
        end

        def close_dictionary
          mark = @operands.rindex(:mark)
          return unless mark

          entries = {}
          @operands.slice!(mark..).drop(1).each_slice(2) do |key, value|
            entries[key] = value if key.is_a?(String)
          end
          @operands << entries
        end

        def operator(word)
          case word
          when "dict"
            @operands.pop
            @operands << {}
          when "dup" then @operands << @operands.last
          when "load" then @operands << lookup(@operands.pop)
          when "bind", "readonly", "executeonly" then nil
          else dictionary_operator(word)
          end
        end

        def dictionary_operator(word)
          case word
          when "begin" then @scopes << dictionary(@operands.pop)
          when "end" then @scopes.pop if @scopes.size > 1
          when "def", "put" then define(word)
          else @operands << dictionary_value(word)
          end
        end

        def dictionary_value(word)
          case word
          when "currentdict" then @scopes.last
          when "userdict" then @scopes.first
          when "findresource" then resource_dictionary
          else lookup(word)
          end
        end

        def dictionary(value)
          value.is_a?(Hash) ? value : {}
        end

        # def writes to the active dictionary. put takes its target from
        # the operand stack, even when that dictionary isn't open.
        def define(word)
          key, value = @operands.pop(2)
          target = word == "put" ? @operands.pop : @scopes.last
          target[key] = value if target.is_a?(Hash) && key.is_a?(String)
        end

        # FontSetInit supplies its own reader even if an outer dictionary
        # has a procedure of the same name.
        def resource_dictionary
          return {} unless @operands.pop(2) == %w[FontSetInit ProcSet]

          { "StartData" => :reader }
        end

        def lookup(name, fallback = nil)
          @scopes.reverse_each do |dict|
            return dict[name] if dict.key?(name)
          end
          fallback
        end
      end
    end
  end
end
