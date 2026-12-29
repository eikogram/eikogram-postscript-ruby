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

        def initialize(tokens)
          @tokens = tokens
          @definitions = {}
        end

        # Only top-level words can define or invoke an image reader. Keep
        # literal bindings without executing the PostScript program.
        def extent_at(end_index)
          @index = end_index - 1
          @procedure = nil
          word = @tokens[@index].value
          binding = @definitions[word]
          if word == "def" || binding == ["{", "bind", "def"]
            record_definition
            return
          end

          @operator = word
          if drawing_procedure?(binding)
            @procedure = binding.drop(1)
            @operator = @procedure.pop
          end
          extent if READERS.include?(@operator)
        end

        private

        def drawing_procedure?(value)
          value.is_a?(Array) && value.first == "{" &&
            READERS.include?(value.last)
        end

        def extent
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

          [:hex, size] if hex_reader?(file)
        end

        def hex_reader?(file)
          return true if file == :hex
          return false unless file in ["{", String => name]

          data_file(@definitions[name]) == :hex
        end

        def record_definition
          value = operand
          key = take_token
          @definitions[key.value] = value if key&.type == :name
        end

        def data_source
          return operand if @planes == 1

          :hex if @planes.times.all? { hex_reader?(data_file(operand)) }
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
          bits = operand
          height = operand
          width = operand
          byte_count(width, height, bits, components)
        end

        # Match the file and buffer consumed by the reader. The read has
        # already happened by the time the procedure handles its boolean.
        def data_file(source)
          case source
          in ["{", _, _, "readstring", *] |
             ["{", _, _, "string", "readstring", *]
            source[1] unless source[2] == "pop"
          in ["{", "currentfile", _, "readhexstring", *] |
             ["{", "currentfile", _, "string", "readhexstring", *]
            :hex unless source[2] == "pop"
          else
            source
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
          width, height, bits = [width, height, bits].map do |value|
            @definitions.fetch(value, value)
          end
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
          return @procedure.pop if @procedure

          token = operand_token
          return unless token

          opener = OPENERS[token.type]
          return composite(opener, depth + 1) if opener

          value = token_value(token)
          return filtered_source if value == "filter"
          if value == "load" && peek_token&.type == :name
            return @definitions[take_token.value]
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
