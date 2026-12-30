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
          when Model::Literals::Dictionary then visit_dictionary(item)
          when Model::Literals::Procedure then @operands << item
          else @operands << nil
          end
        end

        def visit_dictionary(item)
          @operands << :mark
          item.elements.each { |entry| visit_node(entry) }
          close_dictionary
        end

        # Retain the tokens of a procedure as a single operand. Its
        # definitions only take effect if the procedure is called.
        def visit_token(token)
          if @depth.positive?
            collect_token(token)
          elsif %i[proc_open array_open].include?(token.type)
            @depth = 1
            @procedure = token.type == :proc_open ? [] : nil
          else
            visit_operand(token)
          end
        end

        def collect_token(token)
          case token.type
          when :proc_open, :array_open then @depth += 1
          when :proc_close, :array_close then @depth -= 1
          end
          if @depth.zero?
            @operands << @procedure
          elsif @procedure
            @procedure << token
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
          else container_operator(word)
          end
        end

        def container_operator(word)
          case word
          when "get"
            target, key = @operands.pop(2)
            @operands << dictionary(target)[key]
          when "copy"
            source, target = @operands.pop(2)
            @operands << dictionary(target).merge!(dictionary(source))
          else dictionary_operator(word)
          end
        end

        def dictionary_operator(word)
          case word
          when "begin" then @scopes << dictionary(@operands.pop)
          when "end" then @scopes.pop if @scopes.size > 1
          when "def", "put", "store" then define(word)
          else reference(dictionary_value(word))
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

        # Inspect direct calls without recursively expanding user code.
        def reference(value)
          case value
          when Array then visit_call(value) { |token| visit_token(token) }
          when Model::Literals::Procedure
            visit_call(value.body) { |item| visit_node(item) }
          else @operands << value
          end
        end

        def visit_call(body, &block)
          return if @in_call

          @in_call = true
          body.each(&block)
          @in_call = false
        end

        def dictionary(value)
          value.is_a?(Hash) ? value : {}
        end

        # store replaces an existing binding wherever it was found, falling
        # back to def in the current dictionary for a new name.
        def define(word)
          key, value = @operands.pop(2)
          target = case word
                   when "put" then @operands.pop
                   when "store" then owner(key) || @scopes.last
                   else @scopes.last
                   end
          target[key] = value if target.is_a?(Hash) && key.is_a?(String)
        end

        # FontSetInit supplies its own reader even if an outer dictionary
        # has a procedure of the same name.
        def resource_dictionary
          return {} unless @operands.pop(2) == %w[FontSetInit ProcSet]

          { "StartData" => :reader }
        end

        def lookup(name, fallback = nil)
          dict = owner(name)
          dict ? dict[name] : fallback
        end

        def owner(name)
          @scopes.reverse_each.find { |dict| dict.key?(name) }
        end
      end
    end
  end
end
