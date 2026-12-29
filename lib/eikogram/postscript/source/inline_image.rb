# frozen_string_literal: true

module Eikogram
  module Postscript
    module Source
      # Recognise statically sized currentfile images and self-delimiting
      # ASCII85 streams. Work backwards from the image operator so an
      # unrelated currentfile elsewhere cannot turn later code into data.
      class InlineImage
        OPENERS = { array_close: :array_open, proc_close: :proc_open,
                    dict_close: :dict_open }.freeze

        READERS = %w[image imagemask colorimage readstring].freeze

        Scope = Struct.new(:bindings, :duplicate_index)
        private_constant :Scope

        def initialize(tokens, &on_scope)
          @tokens = tokens
          @on_scope = on_scope
          @dictionaries = [Scope.new({})]
          @literal_bindings = {}.compare_by_identity
          @locals = {}
          @operands = []
        end

        # Only top-level words can define or invoke an image reader. Keep
        # literal bindings without executing the PostScript program.
        def extent_at(end_index)
          @index = end_index - 1
          @operands.clear
          @locals.clear
          word = @tokens[@index].value
          return change_scope(word) if %w[begin end].include?(word)

          binding = definition(word)
          if word == "def" || binding == ["{", "bind", "def"]
            return define_operand(end_index)
          end

          return extent(word) if READERS.include?(word)

          procedure_extent(binding) if binding in ["{", *]
        end

        # The AST builder keys its procedure bindings by this same identity.
        def current_dictionary
          @dictionaries.last.bindings
        end

        private

        def change_scope(word)
          if word == "begin"
            open_scope
          elsif @dictionaries.size > 1
            @closed_scope = @dictionaries.pop
            @duplicate_at = @closed_scope.duplicate_index && @index
            @on_scope&.call(nil)
          end
          nil
        end

        def open_scope
          value = operand
          duplicate = value == "dup"
          value = operand if duplicate
          dictionary = dictionary_bindings(value)
          @dictionaries << Scope.new(dictionary, duplicate && @index)
          @on_scope&.call(dictionary)
        end

        # Keep a literal dictionary's entries intact for /name load image.
        def dictionary_bindings(value)
          dictionary = dictionary_value(value)
          return @literal_bindings[dictionary] ||= {} if dictionary?(dictionary)

          dictionary || {}
        end

        def dictionary_value(value)
          return @dictionaries.first.bindings if value == "userdict"

          if value == "dict"
            operand # capacity
            return {}
          end

          value = resolve(value) if value.is_a?(String)
          value if value.is_a?(Hash) || dictionary?(value)
        end

        def definition(name, fallback = nil)
          @dictionaries.reverse_each do |scope|
            return scope.bindings[name] if scope.bindings.key?(name)
          end
          fallback
        end

        # In /P n dict dup def begin the following begin uses the same
        # dictionary as a later P begin.
        def define_operand(end_index)
          value = operand
          duplicate = value == "dup"
          value = definition_value(duplicate ? operand : value)
          record_definition(current_dictionary, value)
          @duplicate_definition = duplicate && value
          @after_definition = end_index
          @before_definition = @index
          nil
        end

        # Follow executable names only. A nested literal procedure stays an
        # operand until called. Bound the total expansions, including cycles
        # and repeated calls, independently for each top-level invocation.
        def each_instruction(body, budget = AstBuilder::MAX_PROC_DEPTH, &block)
          budget -= 1
          body.drop(1).each do |item|
            target = item.is_a?(String) && resolve(item)
            if target in ["{", *]
              return 0 if budget.zero?

              budget = each_instruction(target, budget, &block)
              return 0 if budget.zero?
            else
              yield item
            end
          end
          budget
        end

        # A drawing procedure reads at its call site. Continue tracking
        # dictionary changes after the image, e.g. /draw { F begin a end }.
        def procedure_extent(body)
          result = nil
          each_instruction(body) do |item|
            case item
            when *READERS then result ||= extent(item)
            when "begin", "end" then change_scope(item)
            when "def" then record_definition(@locals)
            when "gsave", "grestore" then next
            else @operands << item
            end
          end
          result
        end

        def extent(operator)
          @operator = operator
          return string_length if @operator == "readstring"

          components = component_count
          return unless components

          source = data_source
          return unless source
          return dictionary_extent(source) if dictionary?(source)

          image_extent(source) { positional_extent(components) }
        end

        def image_extent(source)
          file = data_file(source)
          return :ascii85 if file == :ascii85

          size = yield
          return unless size

          return size if file == "currentfile"

          [:hex, size] if file == :hex
        end

        def resolve(value)
          @locals.fetch(value) { definition(value, value) }
        end

        def record_definition(bindings, value = operand)
          operand if value == "string" # buffer length
          key = operand
          return unless key.is_a?(String) && key.start_with?("/")

          bindings[key.delete_prefix("/")] = value == "exch" ? operand : value
        end

        # /P n dict dup begin ... end def leaves the original dictionary
        # and its key on the operand stack while the duplicate is in use.
        def definition_value(value)
          if value == "end" && @duplicate_at == @index
            @index = @closed_scope.duplicate_index
            return @closed_scope.bindings
          end

          dictionary_value(value) || value
        end

        def data_source
          return operand if @planes == 1

          :hex if @planes.times.all? { data_file(operand) == :hex }
        end

        def string_length
          return unless operand == "string"

          length = operand
          length if length.is_a?(Integer) && length.positive? &&
            operand == "currentfile"
        end

        def component_count
          @planes = 1
          return 1 unless @operator == "colorimage"

          count = operand
          return unless [1, 3, 4].include?(count)

          case operand
          when "false" then count
          when "true"
            @planes = count
            1
          end
        end

        def positional_extent(components)
          operand # image matrix
          bits = dimension
          height = dimension
          width = dimension
          byte_count(width, height, bits, components)
        end

        # Fold only literal integer expressions in image dimensions. The AST
        # still contains the original operands and arithmetic operators.
        def dimension(depth = 0)
          return if depth >= AstBuilder::MAX_PROC_DEPTH

          value = resolve(operand)
          return value unless %w[add sub mul idiv].include?(value)

          right = dimension(depth + 1)
          left = dimension(depth + 1)
          return unless left.is_a?(Integer) && right.is_a?(Integer)

          calculate(value, left, right)
        end

        def calculate(operator, left, right)
          case operator
          when "add" then left + right
          when "sub" then left - right
          when "mul" then left * right
          when "idiv" then left.quo(right).to_i unless right.zero?
          end
        end

        # Match the file and buffer consumed by the reader. The read has
        # already happened by the time the procedure handles its boolean.
        def data_file(source)
          return source unless source in ["{", *]

          words = []
          each_instruction(source) do |item|
            words << item
            break if words.length == 4
            break if %w[readstring readhexstring].include?(item)
          end
          reader = words.pop
          file = reader_file(words)
          return file if reader == "readstring"

          :hex if reader == "readhexstring" && file == "currentfile"
        end

        def reader_file(words)
          case words
          in [buffer, file, "exch"]
            resolve(file) unless buffer == "pop"
          in [_, _] | [_, _, "string"]
            resolve(words[0]) unless words[1] == "pop"
          else
            nil
          end
        end

        def dictionary?(source)
          source.is_a?(Array) && source.first == "<<"
        end

        def dictionary_extent(entries)
          image_extent(field(entries, "/DataSource")) do
            byte_count(field(entries, "/Width"), field(entries, "/Height"),
                       field(entries, "/BitsPerComponent"),
                       decode_components(field(entries, "/Decode")))
          end
        end

        def decode_components(decode)
          return 1 unless decode.is_a?(Array)

          (decode.size - 1) / 2
        end

        def field(entries, key)
          index = entries.index(key)
          entries[index + 1] if index
        end

        def byte_count(width, height, bits, components)
          bits = 1 if @operator == "imagemask"
          width, height, bits = [width, height, bits].map { |n| resolve(n) }
          dimensions = [width, height, bits, components]
          return unless dimensions.all? { |n| n.is_a?(Integer) && n.positive? }

          row_bits = width * components * bits
          ((row_bits + 7) / 8) * height * @planes
        end

        # DSC comments remain in the token stream for the AST builder, but
        # never occupy an operand slot, including inside a composite.
        def peek_token
          @index -= 1 while @index.positive? && @tokens[@index - 1].type == :dsc
          @tokens[@index - 1] if @index.positive?
        end

        def take_token
          token = peek_token
          @index -= 1 if token
          token
        end

        # bind leaves the procedure on the stack as the same operand.
        def operand_token
          token = take_token
          return token unless token&.type == :operator && token.value == "bind"

          peek_token&.type == :proc_close ? take_token : token
        end

        # A composite counts as one operand. Preserve literal slashes and
        # ignore string contents, even when they spell an operator name.
        def operand(depth = 0)
          return @operands.pop unless @operands.empty?

          # Arguments can precede a call or a series of /name exch def
          # bindings. Continue below the operands used by the previous def.
          if depth.zero? && peek_token && @index == @after_definition
            @index = @before_definition
            return @duplicate_definition if @duplicate_definition
          end

          token = operand_token
          return unless token

          opener = OPENERS[token.type]
          return composite(opener, depth + 1) if opener

          value = token_value(token)
          return filtered_source if value == "filter"
          if value == "load" && peek_token&.type == :name
            return definition(take_token.value)
          end

          value
        end

        def token_value(token)
          case token&.type
          when :number then Integer(token.value, 10, exception: false)
          when :name then "/#{token.value}"
          when :operator then token.value
          end
        end

        # In a filter chain only the filter reading currentfile determines
        # the extent in the source. Never size compressed bytes as raw rows.
        def filtered_source
          while peek_token&.type == :name
            filter = take_token
            source = token_value(take_token)
            next if source == "filter"

            return :ascii85 if source == "currentfile" &&
              filter.value == "ASCII85Decode"

            break
          end
          nil
        end

        def composite(open_type, depth)
          if depth > AstBuilder::MAX_PROC_DEPTH
            raise RecursionLimitError, "composite depth exceeded #{AstBuilder::MAX_PROC_DEPTH}"
          end

          items = []
          while (token = peek_token)
            if token.type == open_type
              return items.push(take_token.value).reverse
            end

            items << operand(depth)
          end
          nil
        end
      end
    end
  end
end
