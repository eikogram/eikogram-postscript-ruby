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
        CONTROL = %w[if ifelse exec stopped repeat for forall].freeze
        TRACKED_EFFECTS = %w[currentfile begin forall].freeze
        COMPARISONS = { "eq" => :==, "ne" => :!=, "ge" => :>=, "gt" => :>,
                        "le" => :<=, "lt" => :< }.freeze
        NUMERIC = (%w[add sub mul idiv div cvi] + COMPARISONS.keys).freeze
        NON_OPERANDS = %i[dsc inline_data].freeze
        INITIAL_DICTIONARIES = %w[globaldict userdict].freeze

        Buffer = Struct.new(:bytesize)
        BoundReader = Struct.new(:name)
        private_constant :Buffer, :BoundReader

        # Ordinary calls are already resolved by AstBuilder. Only follow
        # bodies if the document can read data or change visible scopes.
        def self.tracking_needed?(tokens)
          tokens.any? { |token| TRACKED_EFFECTS.include?(token.value) }
        end

        def initialize(tokens, &on_scope)
          @tokens = tokens
          @on_scope = on_scope
          @named_dictionaries = { "userdict" => {}, "globaldict" => {},
                                  "statusdict" => {}, "systemdict" => {} }
          @dictionaries = @named_dictionaries.values_at(*INITIAL_DICTIONARIES)
          @dictionaries.each { |dictionary| @on_scope&.call(dictionary) }
          @literal_bindings = {}.compare_by_identity
          @operands = []
          @active = {}.compare_by_identity
          @neutral = {}.compare_by_identity
          @stack_base = 0
          @revision = 0
          @undo_scopes = []
          @start = 0
        end

        # The lexer and AST builder both visit every top-level operator.
        # Collect the intervening literals once, leaving composite bodies
        # dormant until a known procedure is called or a branch selected.
        def extent_at(end_index)
          collect_literals(end_index - 1) if @start < end_index - 1
          @start = end_index
          @undo_scopes.clear
          @bind_budget = AstBuilder::MAX_PROC_DEPTH
          # Acyclic procedure graphs can also expand exponentially. Allow
          # work proportional to source size, independently of nesting depth.
          @work = end_index * AstBuilder::MAX_PROC_DEPTH
          catch(:incomplete_call) do
            value = resolve(@tokens[end_index - 1].value)
            return procedure_extent(value) if value in ["{", *]

            return instruction(value)
          end
          abandon_call
        end

        # The AST builder keys its procedure bindings by this same identity.
        def current_dictionary
          @dictionaries.last
        end

        private

        def abandon_call
          @operands.clear
          @undo_scopes.reverse_each do |dictionary|
            dictionary ? @dictionaries.push(dictionary) : @dictionaries.pop
            @on_scope&.call(dictionary)
          end
          bindings_changed
          nil
        end

        def bindings_changed
          @neutral.clear
          @revision += 1
        end

        def collect_literals(index)
          @index = index
          items = []
          items << literal while peek_token
          @operands.concat(items.reverse!)
        end

        def operand
          @revision += 1 if @operands.size <= @stack_base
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
          when "dup", "exch", "pop", "index" then rearrange(value)
          else @operands << result_of(value)
          end
        end

        def rearrange(value)
          @revision += 1 unless value == "pop"
          case value
          when "dup" then @operands << @operands.last
          when "exch" then @operands.concat(@operands.pop(2).reverse)
          when "pop" then operand
          when "index" then duplicate_at(operand)
          end
        end

        def duplicate_at(index)
          @operands << @operands[-1 - index] if valid_index?(index, @operands)
        end

        def result_of(value)
          return value unless value.is_a?(String)

          case value
          when "string" then Buffer.new(operand)
          when "filter" then filter_file
          when "known", "where", "not" then condition(value)
          when *NUMERIC then numeric_result(value)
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
          bindings_changed
          if word == "begin"
            dictionary = scope_dictionary
            @undo_scopes << nil
            @dictionaries << dictionary
            @on_scope&.call(dictionary)
          elsif @dictionaries.size > INITIAL_DICTIONARIES.size
            @undo_scopes << @dictionaries.pop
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
          key = operand
          container = operand
          if container in ["[", *]
            return resolve(container[key + 1]) if valid_index?(key, container)

            return
          end

          dictionary_bindings(container)&.fetch(name_key(key), nil)
        end

        def valid_index?(index, items)
          index.is_a?(Integer) && index >= 0 && index < items.size
        end

        def load_name(value)
          key = name_key(value)
          resolve(key) if key
        end

        def assign(operator)
          bindings_changed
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
          return copy_dictionary if operator == "forall"
          return loop_extent(operator) if %w[repeat for].include?(operator)

          branch = selected_branch(operator)
          return unless branch in ["{", *]

          result = procedure_extent(branch)
          @operands << nil if operator == "stopped"
          result
        end

        # A fixed-size row reader consumes one contiguous payload. Inspect
        # one row and scale its byte count without running a PostScript loop.
        def loop_extent(operator)
          body = operand
          count = operator == "for" ? for_count : operand
          return unless count.is_a?(Integer) && count.positive?
          return unless body in ["{", *]

          repeated_extent(procedure_extent(body), count)
        end

        def repeated_extent(row, count)
          return row if count == 1

          case row
          in [:hex, Integer => size] then [:hex, size * count]
          in Integer then row * count
          else nil
          end
        end

        def for_count
          last = operand
          step = operand
          first = operand
          return unless [first, step, last].all?(Integer)
          return if step.zero?

          count = (last - first).div(step) + 1
          @operands << first if count.positive?
          count
        end

        # P {def} forall imports P's definitions into the current dictionary.
        # The AST builder retains the matching typed procedure objects.
        def copy_dictionary
          body = operand
          source = dictionary_bindings(operand)
          return unless body == ["{", "def"] && source

          bindings_changed
          current_dictionary.merge!(source)
          @on_scope&.call(source, :copy)
          nil
        end

        def selected_branch(operator)
          return operand if %w[exec stopped].include?(operator)

          alternate = operand if operator == "ifelse"
          consequent = operand
          case operand
          when "true" then consequent
          when "false" then alternate
          else consequent if consequent == alternate
          end
        end

        # A bound operator retains its meaning even if the procedure is
        # subsequently installed under that operator's own name.
        def bind_readers(body)
          return unless body in ["{", *]
          return if @bind_budget.zero?

          bindings_changed
          @bind_budget -= 1
          body.map! do |item|
            bind_readers(item) if item.is_a?(Array)
            reader = resolve(item)
            READERS.include?(reader) ? BoundReader.new(reader) : item
          end
        end

        # Skip a repeated call only if it left the stack unchanged, never
        # used a caller operand and had no reader or dictionary effects.
        # Inspecting a reader always needs the actual words.
        def each_instruction(body, inspect_reader: false, &block)
          parent_base = @stack_base
          return if !inspect_reader && @neutral.key?(body)

          @stack_base = @operands.size
          revision = @revision
          expand(body, inspect_reader, &block)
          return if inspect_reader || @revision != revision

          @neutral[body] = true if @stack_base == @operands.size
        ensure
          @stack_base = parent_base
        end

        def enter_call(body)
          @work -= body.size
          if @work.negative? || @active.key?(body) ||
              @active.size >= AstBuilder::MAX_PROC_DEPTH
            throw :incomplete_call
          end

          @active[body] = true
        end

        def expand(body, inspect_reader, &block)
          enter_call(body)
          body.drop(1).each do |item|
            target = resolve(item)
            if item.is_a?(String) && (target in ["{", *])
              each_instruction(target, inspect_reader: inspect_reader, &block)
            else
              yield target
            end
          end
        ensure
          @active.delete(body)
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
          @revision += 1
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

        # Fold only known numeric operands. Keep the arithmetic bounded
        # even in a long sequence of dup mul.
        def numeric_result(value)
          return integer_conversion(operand) if value == "cvi"

          right = operand
          left = operand
          return unless bounded_number?(left) && bounded_number?(right)

          test = COMPARISONS[value]
          return left.public_send(test, right).to_s if test

          calculate(value, left, right)
        end

        def bounded_number?(value)
          value.is_a?(Numeric) && value.abs <= 2**32
        end

        def integer_conversion(value)
          value.to_i if value.is_a?(Numeric) && value.finite?
        end

        def calculate(operator, left, right)
          case operator
          when "add" then left + right
          when "sub" then left - right
          when "mul" then left * right
          when "div", "idiv" then quotient(operator, left, right)
          end
        end

        def quotient(operator, left, right)
          return if right.zero?

          operator == "div" ? left.fdiv(right) : left.quo(right).to_i
        end

        # Match the file and buffer consumed by the reader. The read has
        # already happened by the time the procedure handles its boolean.
        def data_file(source)
          return source unless source in ["{", *]

          words = []
          each_instruction(source, inspect_reader: true) do |item|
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
