# frozen_string_literal: true

module Eikogram
  module Postscript
    module Source
      # Recognise statically sized currentfile images and self-delimiting
      # ASCII85 streams. Work backwards from the image operator so an
      # unrelated currentfile elsewhere cannot turn later code into data.
      class InlineImage
        HexData = Struct.new(:byte_count)

        # Track simple bindings once, in source order. A procedure's writes
        # matter when it is invoked or selected by a conditional.
        class Bindings
          SCOPES = %w[begin end save restore].freeze
          EXECUTORS = %w[exec repeat for forall loop stopped].freeze
          PROCEDURE_MODIFIERS = %w[bind readonly executeonly].freeze
          MUTATIONS = (SCOPES + EXECUTORS +
            %w[def store put undef if ifelse]).freeze

          def initialize
            # Boolean names can be redefined. An unknown write must also
            # invalidate these defaults, just like any other binding.
            @dictionaries = [{ "true" => true, "false" => false }]
            @saves = []
            @changes = []
          end

          def [](name)
            dictionary(name)&.[](name)
          end

          # Process each top-level operator once. Give the lexer and AST
          # builder the same reader even when a delimiter prevents a read.
          def observe(tokens, end_index = tokens.length)
            word = tokens[end_index - 1].value
            procedure = procedure_for(word)
            if procedure || MUTATIONS.include?(word)
              cursor = InlineImage.new(tokens, end_index: end_index - 1,
                                               bindings: self)
              update(word, procedure, cursor)
            end
            return unless Lexer::DATA_READERS.include?(word) || procedure

            InlineImage.new(tokens, end_index: end_index, bindings: self,
                                    procedure: procedure)
          end

          private

          def procedure_for(word)
            value = self[word]
            value if value.is_a?(Array) && value.first == "{"
          end

          def update(word, procedure, cursor)
            case word
            when *SCOPES then scope(word, cursor)
            when "def", "store", "put", "undef" then write(cursor, word)
            when "if", "ifelse" then conditional(cursor, word)
            when *EXECUTORS then execute(cursor, word)
            else apply_setter(procedure, cursor)
            end
          end

          # Only exec supplies the caller's operands exactly once. A loop
          # may skip its body or supply different operands on each pass.
          def execute(cursor, word)
            procedure = cursor.procedure_operand
            return invalidate unless procedure
            return apply_setter(procedure, cursor) if word == "exec"

            invalidate if may_write?(procedure)
          end

          def conditional(cursor, word)
            condition, if_true, if_false = cursor.conditional_operands(word)
            return invalidate unless if_true

            case condition
            when true then apply_setter(if_true, cursor)
            when false then apply_setter(if_false, cursor) if if_false
            else
              invalidate if may_write?([if_true, if_false])
            end
          end

          def scope(word, cursor)
            case word
            when "begin" then @dictionaries.push(cursor.scope)
            when "end" then @dictionaries.pop if @dictionaries.size > 1
            when "save" then @saves.push(@changes.size)
            when "restore" then restore
            end
          end

          def write(cursor, word)
            return invalidate if word == "undef"

            pair = cursor.binding_pair
            return invalidate unless pair

            target = word == "put" ? cursor.put_target : word
            return invalidate unless target

            assign(*pair, target)
          end

          # A write with an unknown key can supersede any previous size or
          # reader. Fall back to ordinary tokens until a new definition.
          def invalidate
            @dictionaries.each(&:clear)
            @changes.clear
            @saves.fill(0)
          end

          def restore
            mark = @saves.pop
            return unless mark

            while @changes.size > mark
              dict, name, previous = @changes.pop
              previous.nil? ? dict.delete(name) : dict[name] = previous
            end
          end

          def dictionary(name)
            @dictionaries.reverse_each.find do |dict|
              dict.key?(name) || dict.default
            end
          end

          def assign(name, value, operation)
            target = @dictionaries.first if operation == "userdict"
            target = dictionary(name) if operation == "store"
            target ||= @dictionaries.last
            @changes << [target, name, target[name]] unless @saves.empty?
            target[name] = value.nil? ? :unknown : value
          end

          def apply_setter(procedure, cursor)
            case procedure
            in ["{", %r{\A/} => key, Integer | "exch" => value,
                "def" | "store" => op]
              value = cursor.dimension if value == "exch"
              assign(key.delete_prefix("/"), value, op)
            in ["{", *modifiers, "def" | "store" => op] if
              modifiers.all? { |word| PROCEDURE_MODIFIERS.include?(word) }
              # Helpers like { bind def } take both operands from the caller.
              write(cursor, op)
            else
              invalidate if may_write?(procedure)
            end
          end

          def may_write?(procedure)
            procedure.flatten.any? do |op|
              MUTATIONS.include?(op) || procedure_for(op)
            end
          end
        end

        OPENERS = { array_close: :array_open, proc_close: :proc_open,
                    dict_close: :dict_open }.freeze

        def initialize(tokens, end_index: tokens.length, bindings: {},
                       procedure: nil)
          @tokens = tokens
          @index = end_index
          @bindings = bindings
          @invoked = procedure
        end

        def extent(&infer_hex_bytes)
          @operator = image_operator
          return string_length if @operator == "readstring"
          return unless %w[image imagemask colorimage].include?(@operator)

          components = component_count
          return unless components

          source = reader
          return dictionary_extent(source) if dictionary?(source)
          return planar_extent(source, components) if @planar

          image_extent(source, infer_hex_bytes) do |infer|
            positional_extent(components, infer)
          end
        end

        # A literal dictionary can shadow a previously known dimension.
        # An opaque dictionary may shadow any name until the matching end.
        def scope
          entries = operand
          return {} if entries == "dict"
          return Hash.new(:unknown) unless dictionary?(entries)

          entries.drop(1).each_slice(2).with_object({}) do |(key, value), dict|
            return Hash.new(:unknown) unless literal_name?(key)

            dict[key.delete_prefix("/")] = value || :unknown
          end
        end

        def put_target
          target = operand
          target if %w[userdict currentdict].include?(target)
        end

        def procedure_operand
          body = operand
          body if body in ["{", *]
        end

        # Only literal procedures give us a reliable position for the test.
        # A computed test leaves both branches possible.
        def conditional_operands(word)
          branches = Array.new(word == "ifelse" ? 2 : 1) { procedure_operand }
          return unless branches.all?

          [@bindings[operand], *branches.reverse]
        end

        # Only trust the key once the entire value has been consumed. In
        # /w /v load def, for example, /v belongs to the expression for w.
        def binding_pair
          value = operand || :unknown
          if value == "exch"
            key = operand
            value = dimension
          else
            value = binding_value(value)
            return if value.nil?

            key = operand
          end
          return unless literal_name?(key)

          [key.delete_prefix("/"), value]
        end

        # Resolve simple integer expressions without executing PostScript.
        def dimension(value = operand, depth = 0)
          return if depth >= AstBuilder::MAX_PROC_DEPTH
          return value unless value.is_a?(String)
          return resolve(value) unless %w[add sub mul idiv].include?(value)

          right = dimension(operand, depth + 1)
          left = dimension(operand, depth + 1)
          calculate(value, left, right) if integer?(left) && integer?(right)
        end

        private

        def resolve(value)
          return value unless value.is_a?(String)
          return :currentfile if value == "currentfile"

          @bindings[value]
        end

        def loaded_value
          name = operand
          @bindings[name.delete_prefix("/")] if literal_name?(name)
        end

        def binding_value(value)
          return loaded_value if value == "load"
          return value unless value.is_a?(String)
          return :unknown if literal_name?(value)
          return :unknown if value == "string" && dimension

          scalar_value(value)
        end

        def scalar_value(word)
          value = dimension(word)
          return value if integer?(value)

          value if [true, false, :currentfile].include?(value)
        end

        # Repeated definitions can reuse the same integer on both sides.
        # Only fold arithmetic within the PostScript integer range.
        def integer?(value)
          value.is_a?(Integer) && value.bit_length <= 31
        end

        def literal_name?(value)
          value.is_a?(String) && value.start_with?("/")
        end

        def image_operator
          return operand unless @invoked

          # A reader can be followed by cleanup such as grestore. Only
          # direct operators execute here, not those in nested literals.
          index = @invoked.index { |word| Lexer::DATA_READERS.include?(word) }
          return unless index

          @procedure = @invoked[1...index]
          @invoked[index]
        end

        def string_length
          return unless operand == "string"

          length = operand
          length if length.is_a?(Integer) && length.positive? &&
            resolve(operand) == :currentfile
        end

        def component_count
          return 1 unless @operator == "colorimage"

          count = operand
          return unless [1, 3, 4].include?(count)

          flag = operand
          @planar = flag == "true"
          count if @planar || flag == "false"
        end

        # Each plane is padded to a byte boundary independently.
        def planar_extent(source, components)
          return unless data_file(source) == :hex

          (components - 1).times do
            return unless data_file(reader) == :hex
          end

          size = positional_extent(1)
          HexData.new(size * components) if size
        end

        def reader
          source = operand
          case source
          in "load" then loaded_value
          in ["{", String => name]
            @bindings[name]
          else
            source
          end
        end

        def positional_extent(components, infer_hex_bytes = nil)
          operand # image matrix
          bits = dimension
          height = dimension
          width = dimension
          if width.nil? || width == :unknown
            return infer_hex_bytes&.call(height)
          end

          byte_count(width, height, bits, components)
        end

        def calculate(value, left, right)
          case value
          when "add" then left + right
          when "sub" then left - right
          when "mul" then left * right
          when "idiv" then left.quo(right).truncate unless right.zero?
          end
        end

        def image_extent(source, infer_hex_bytes = nil)
          case data_file(source)
          when :ascii85 then :ascii85
          when :currentfile then yield
          when :hex
            count = yield(infer_hex_bytes)
            HexData.new(count) if count
          end
        end

        # Match the file and buffer consumed by the reader. The read has
        # already happened by the time the procedure handles its boolean.
        def data_file(source)
          case source
          in ["{", _, _, "readhexstring", *] |
             ["{", _, _, "string", "readhexstring", *]
            :hex if source[2] != "pop" && resolve(source[1]) == :currentfile
          in ["{", _, _, "readstring", *] |
             ["{", _, _, "string", "readstring", *]
            resolve(source[1]) unless source[2] == "pop"
          else
            resolve(source)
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
          resolve(entries[index + 1]) if index
        end

        def byte_count(width, height, bits, components)
          bits = 1 if @operator == "imagemask"
          dimensions = [width, height, bits, components]
          return unless dimensions.all? { |n| n.is_a?(Integer) && n.positive? }

          row_bits = width * components * bits
          ((row_bits + 7) / 8) * height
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
          return @procedure.pop if @procedure

          token = operand_token
          return unless token

          opener = OPENERS[token.type]
          return composite(opener, depth + 1) if opener

          value = token_value(token)
          value == "filter" ? filtered_source : value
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
