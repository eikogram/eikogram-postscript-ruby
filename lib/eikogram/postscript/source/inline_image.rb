# frozen_string_literal: true

module Eikogram
  module Postscript
    module Source
      # Recognise statically sized currentfile images and self-delimiting
      # ASCII85 streams. Work backwards from the image operator so an
      # unrelated currentfile elsewhere cannot turn later code into data.
      class InlineImage
        HexData = Struct.new(:byte_count)

        OPENERS = { array_close: :array_open, proc_close: :proc_open,
                    dict_close: :dict_open }.freeze

        def initialize(tokens, end_index: tokens.length)
          @tokens = tokens
          @index = end_index
        end

        def extent
          @operator = operand
          return string_length if @operator == "readstring"

          components = component_count
          return unless components

          source = reader
          return dictionary_extent(source) if dictionary?(source)
          return planar_extent(source, components) if @planar

          image_extent(source) { positional_extent(components) }
        end

        private

        def string_length
          return unless operand == "string"

          length = operand
          length if length.is_a?(Integer) && length.positive? &&
            operand == "currentfile"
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
          return source unless source == "load"

          name = operand
          definition(name) if name.is_a?(String) && name.start_with?("/")
        end

        def positional_extent(components)
          operand # image matrix
          bits = dimension
          height = dimension
          width = dimension
          byte_count(width, height, bits, components)
        end

        # Resolve simple integer expressions without executing PostScript.
        def dimension(depth = 0)
          return if depth >= AstBuilder::MAX_PROC_DEPTH

          value = operand
          return value unless value.is_a?(String)
          return definition("/#{value}") unless value == "add"

          right = dimension(depth + 1)
          left = dimension(depth + 1)
          left + right if left.is_a?(Integer) && right.is_a?(Integer)
        end

        # Walk top-level operands so a def inside a procedure cannot shadow
        # a binding. Restore the cursor before reading the next image operand.
        def definition(name)
          saved_index = @index
          while peek_token
            next unless operand == "def"

            value = operand
            return value if operand == name
          end
          nil
        ensure
          @index = saved_index
        end

        def image_extent(source)
          case data_file(source)
          when :ascii85 then :ascii85
          when "currentfile" then yield
          when :hex
            count = yield
            HexData.new(count) if count
          end
        end

        # Match the file and buffer consumed by the reader. The read has
        # already happened by the time the procedure handles its boolean.
        def data_file(source)
          case source
          in ["{", "currentfile", _, "readhexstring", *] |
             ["{", "currentfile", _, "string", "readhexstring", *]
            :hex unless source[2] == "pop"
          in ["{", _, _, "readstring", *] |
             ["{", _, _, "string", "readstring", *]
            source[1] unless source[2] == "pop"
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
