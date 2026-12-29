# frozen_string_literal: true

module Eikogram
  module Postscript
    module Source
      # Track literal operands and dictionary identities in source order.
      # Only statically recognised readers can turn following bytes into data.
      class InlineImage
        OPENERS = { array_close: :array_open, proc_close: :proc_open,
                    dict_close: :dict_open }.freeze

        STRING_READERS = %w[readstring readhexstring].freeze
        READERS = (%w[image imagemask colorimage] + STRING_READERS).freeze
        CONTROL = %w[if ifelse exec repeat].freeze
        NON_OPERANDS = %i[dsc inline_data].freeze
        INITIAL_DICTIONARIES = %w[globaldict userdict].freeze

        Buffer = Struct.new(:bytesize)
        BoundReader = Struct.new(:name)
        private_constant :Buffer, :BoundReader

        def initialize(tokens, &on_scope)
          @tokens = tokens
          @on_scope = on_scope
          @named_dictionaries = { "userdict" => {}, "globaldict" => {},
                                  "statusdict" => {}, "systemdict" => {} }
          @dictionaries = @named_dictionaries.values_at(*INITIAL_DICTIONARIES)
          @dictionaries.each { |dictionary| @on_scope&.call(dictionary) }
          @literal_bindings = {}.compare_by_identity
          @operands = []
          @start = 0
        end

        # The lexer and AST builder both visit every top-level operator.
        # Collect the intervening literals once, leaving composite bodies
        # dormant until a known procedure is called or a branch selected.
        def extent_at(end_index)
          collect_literals(end_index - 1) if @start < end_index - 1
          @start = end_index
          @budget = AstBuilder::MAX_PROC_DEPTH
          value = resolve(@tokens[end_index - 1].value)
          return procedure_extent(value) if value in ["{", *]

          instruction(value)
        end

        # The AST builder keys its procedure bindings by this same identity.
        def current_dictionary
          @dictionaries.last
        end

        private

        def collect_literals(index)
          @index = index
          items = []
          items << literal while peek_token
          @operands.concat(items.reverse!)
        end

        def operand
          @operands.pop
        end

        def instruction(value)
          return extent(value) if READERS.include?(value)
          return control_extent(value) if CONTROL.include?(value)

          track(value)
          nil
        end

        def track(value)
          case value
          when "begin", "end" then change_scope(value)
          when "def", "store", "put" then assign(value)
          when "bind" then bind_readers(@operands.last)
          when "readonly", "gsave", "grestore" then nil
          when "dup", "exch", "pop" then rearrange(value)
          else @operands << result_of(value)
          end
        end

        def rearrange(value)
          case value
          when "dup" then @operands << @operands.last
          when "exch" then @operands.concat(@operands.pop(2).reverse)
          when "pop" then operand
          end
        end

        def result_of(value)
          return value unless value.is_a?(String)

          case value
          when "string" then Buffer.new(operand)
          when "filter" then filter_file
          when "known", "where", "not" then condition(value)
          when "add", "sub", "mul", "idiv" then arithmetic(value)
          else dictionary_operand(value)
          end
        end

        def dictionary_operand(value)
          case value
          when "dict"
            operand # capacity
            {}
          when "currentdict" then current_dictionary
          when "get" then lookup_entry
          when "load" then load_name(operand)
          else @named_dictionaries.fetch(value, value)
          end
        end

        # Only choose a branch when its condition is known.
        def condition(operator)
          value = operand
          case operator
          when "not"
            (value == "false").to_s if %w[true false].include?(value)
          when "known" then known(name_key(value), operand)
          when "where" then where(name_key(value))
          end
        end

        def known(key, value)
          dictionary = dictionary_bindings(value)
          dictionary.key?(key).to_s if key && dictionary
        end

        def where(key)
          return unless key

          dictionary = defining_dictionary(key)
          @operands << dictionary if dictionary
          (!dictionary.nil?).to_s
        end

        def change_scope(word)
          if word == "begin"
            dictionary = scope_dictionary
            @dictionaries << dictionary
            @on_scope&.call(dictionary)
          elsif @dictionaries.size > INITIAL_DICTIONARIES.size
            @dictionaries.pop
            @on_scope&.call(nil)
          end
        end

        def scope_dictionary
          value = operand
          # Both tokenizers represent //P as an empty name followed by /P.
          if @operands.last == "/" && name_key(value)
            operand
            value = load_name(value)
          end
          # A prolog supplied by the enclosing document can leave a name
          # unresolved here. Reopening that name reuses its own dictionary.
          return @named_dictionaries[value] ||= {} if external_name?(value)

          dictionary_bindings(value) || {}
        end

        def external_name?(value)
          value.is_a?(String) && !value.start_with?("/") &&
            !Model::Vocabulary.entry(value)
        end

        # Keep a literal dictionary's entries intact for /name load image.
        def dictionary_bindings(value)
          return value if value.is_a?(Hash)
          return unless dictionary?(value)

          @literal_bindings[value] ||= {}
        end

        def defining_dictionary(name)
          @dictionaries.reverse_each.find { |dictionary| dictionary.key?(name) }
        end

        def resolve(value)
          return value.name if value.is_a?(BoundReader)
          return value unless value.is_a?(String)

          dictionary = defining_dictionary(value)
          dictionary ? dictionary[value] : value
        end

        def name_key(value)
          return unless value.is_a?(String) && value.start_with?("/")

          value.delete_prefix("/")
        end

        def lookup_entry
          key = name_key(operand)
          dictionary_bindings(operand)&.fetch(key, nil)
        end

        def load_name(value)
          key = name_key(value)
          resolve(key) if key
        end

        def assign(operator)
          value = operand
          duplicate = duplicated_dictionary?(operator, value)
          operand if duplicate
          key = name_key(operand)
          dictionary = assignment_dictionary(operator, key)
          dictionary[key] = value if dictionary && key
          @operands << value if duplicate
        end

        # /P n dict dup def begin keeps the duplicated dictionary for begin.
        def duplicated_dictionary?(operator, value)
          operator == "def" && value.is_a?(Hash) && @operands.last.equal?(value)
        end

        def assignment_dictionary(operator, key)
          case operator
          when "put" then dictionary_bindings(operand)
          when "store" then defining_dictionary(key) || current_dictionary
          else current_dictionary
          end
        end

        def control_extent(operator)
          case operator
          when "exec" then branch = operand
          when "repeat"
            branch = operand
            return unless operand == 1
          else branch = selected_branch(operator)
          end
          procedure_extent(branch) if branch in ["{", *]
        end

        def selected_branch(operator)
          alternate = operand if operator == "ifelse"
          consequent = operand
          case operand
          when "true" then consequent
          when "false" then alternate
          end
        end

        # A bound operator retains its meaning even if the procedure is
        # subsequently installed under that operator's own name.
        def bind_readers(body)
          return unless body in ["{", *]
          return if @budget.zero?

          @budget -= 1
          body.map! do |item|
            bind_readers(item) if item.is_a?(Array)
            reader = resolve(item)
            READERS.include?(reader) ? BoundReader.new(reader) : item
          end
        end

        # Bound the total number of expansions per call, including recursive
        # procedures and conditionals. Literal procedures remain operands.
        def each_instruction(body, &block)
          return if @budget.zero?

          @budget -= 1
          body.drop(1).each do |item|
            target = resolve(item)
            if item.is_a?(String) && (target in ["{", *])
              each_instruction(target, &block)
            else
              yield target
            end
            break if @budget.zero?
          end
        end

        def procedure_extent(body)
          result = nil
          each_instruction(body) do |item|
            # A call can restore its dictionary after reading an image.
            extent = instruction(item)
            result ||= extent
          end
          result
        end

        def filter_file
          filter = operand
          file = operand
          return file if %i[ascii85 ascii_hex].include?(file)

          currentfile_filter(filter) if file == "currentfile"
        end

        def currentfile_filter(filter)
          case filter
          when "/ASCII85Decode" then :ascii85
          when "/ASCIIHexDecode" then :ascii_hex
          end
        end

        def extent(operator)
          @operator = operator
          return string_extent if STRING_READERS.include?(operator)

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

          return [:ascii_hex, size] if file == :ascii_hex
          return size if file == "currentfile"

          [:hex, size] if file == :hex
        end

        def data_source
          return operand if @planes == 1

          :hex if @planes.times.all? { data_file(operand) == :hex }
        end

        def string_extent
          buffer = operand
          return unless buffer.is_a?(Buffer) && operand == "currentfile"

          length = buffer.bytesize
          return unless length.is_a?(Integer) && length.positive?

          @operator == "readhexstring" ? [:hex, length] : length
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
          bits = operand
          height = operand
          width = operand
          byte_count(width, height, bits, components)
        end

        # Keep the arithmetic bounded even in a long sequence of dup mul.
        # The AST still contains the original operands and operators.
        def arithmetic(value)
          args = @operands.pop(2)
          return unless args.size == 2
          return unless args.all? { |n| n.is_a?(Integer) && n.bit_length <= 32 }

          calculate(value, *args)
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
            break if STRING_READERS.include?(item)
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
          source.is_a?(Hash) || (source.is_a?(Array) && source.first == "<<")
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
          return entries[key.delete_prefix("/")] if entries.is_a?(Hash)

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
          while @index > @start
            token = @tokens[@index - 1]
            return token unless NON_OPERANDS.include?(token.type)

            @index -= 1
          end
          nil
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
        def literal(depth = 0)
          token = operand_token
          opener = OPENERS[token.type]
          return composite(opener, depth + 1) if opener

          value = token_value(token)
          return filtered_source if value == "filter"
          if value == "load" && peek_token&.type == :name
            return resolve(take_token.value)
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

            if source == "currentfile"
              return currentfile_filter("/#{filter.value}")
            end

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

            items << literal(depth)
          end
          nil
        end
      end
    end
  end
end
