# frozen_string_literal: true

module Eikogram
  module Postscript
    module Source
      # Comment-aware PS lexer.
      #
      # Distinguishes +#+ line comments from +%+ inside string literals,
      # captures DSC comments (lines beginning with +%%+), and tags every
      # token with its source position (line, column).
      #
      # The legacy Tokenizer stripped comments with a global
      # +gsub(/%[^\n\r]*/, " ")+ before lexing, which corrupted +%+ chars
      # inside string literals. This implementation walks the source as a
      # state machine so +%+ inside (...) or <...> survives.
      class Lexer
        attr_reader :source, :position, :line, :column

        def initialize(source, &on_data)
          @source = source.to_s
          @on_data = on_data
          @composite_depth = 0
          @position = 0
          @line = 1
          @column = 1
          @tokens = []
          @inline_image = InlineImage.new(@tokens) if @source.include?("currentfile")
          @state = :top
        end

        def tokenize
          until eos?
            case @state
            when :top        then scan_top
            when :string     then scan_string_body
            when :hexstring  then scan_hexstring_body
            when :comment    then scan_comment_body
            when :dsc        then scan_dsc_body
            end
          end
          @tokens.freeze
        end

        def self.tokenize(source)
          new(source).tokenize
        end

        # Escapes in a literal string that stand for one character. Any
        # other escaped character stands for itself, except octal digits.
        ESCAPES = {
          "n" => "\n", "r" => "\r", "t" => "\t", "b" => "\b", "f" => "\f",
          "\\" => "\\", "(" => "(", ")" => ")"
        }.freeze

        # The value of a literal string from the bytes between its outer
        # parentheses: escapes expanded, \ddd octal (1-3 digits) taken
        # modulo 256. The value is always ASCII-8BIT: a PostScript string
        # is a sequence of bytes, whatever they contain.
        def self.decode_string(raw)
          value = String.new(encoding: Encoding::BINARY)
          index = 0
          while index < raw.bytesize
            byte = raw.getbyte(index)
            index += 1
            if byte == 92 && index < raw.bytesize # backslash
              index = decode_escape(raw, index, value)
            else
              value << byte
            end
          end
          value
        end

        # Keep the hex digits in ASCII-8BIT. HexLiteral#bytes unpacks them.
        def self.decode_hex(raw)
          raw.b.delete("^0-9a-fA-F")
        end

        def self.decode_escape(raw, index, value)
          char = raw.getbyte(index).chr
          if (replacement = ESCAPES[char])
            value << replacement
            index + 1
          elsif ("0".."7").cover?(char)
            digits = raw.byteslice(index, 3)[/\A[0-7]+/]
            value << (digits.to_i(8) & 0xFF)
            index + digits.bytesize
          else
            value << char
            index + 1
          end
        end
        private_class_method :decode_escape

        private

        def eos? = @position >= @source.bytesize

        def peek(offset = 0)
          @source.getbyte(@position + offset)
        end

        def advance
          byte = @source.getbyte(@position)
          @position += 1
          if byte == 10 || (byte == 13 && peek != 10) # LF, CRLF or lone CR
            @line += 1
            @column = 1
          else
            @column += 1
          end
          byte
        end

        def scan_top
          skip_whitespace and return
          byte = peek
          return if byte.nil?

          char = byte.chr

          case char
          when "%"        then start_dsc_or_comment
          when "("        then start_string
          when "<"
            if peek(1) == 60 # <<
              emit(:dict_open, "<<")
            else
              start_hexstring
            end
          when ">"        then maybe_close_dict
          when ")"        then unbalanced_paren!
          when "{"        then emit(:proc_open, "{")
          when "}"        then emit(:proc_close, "}")
          when "["        then emit(:array_open, "[")
          when "]"        then emit(:array_close, "]")
          # Deviation, deliberate: a leading backslash also starts a
          # literal name here, while the Guide starts literal names with
          # "/" only (guide: docs/syntax/operators.adoc, "Literal Names";
          # docs/syntax/tokens.adoc lists the delimiters without the
          # backslash, so "\Name" would be an ordinary executable name).
          # It matches the PARG grammar's literal_name rule
          # ("/" / "\\"), and NativeLexer must produce exactly Lexer's
          # tokens. Needs the same grammar change first (issue #26).
          when "/", "\\" then start_name_with_slash
          else
            scan_word_or_number
          end
        end

        def skip_whitespace
          consumed = false
          until eos?
            byte = peek
            break unless whitespace_byte?(byte)

            advance
            consumed = true
          end
          consumed
        end

        # Deviation, deliberate: this set includes VT (0x0B), which the
        # Guide's whitespace list does not (guide: docs/syntax/tokens.adoc,
        # "Whitespace" — only NUL HT LF FF CR SPACE). It matches the PARG
        # grammar's ws rule (postscript-parg postscript.parg, "VT is
        # included to match the lexer"), and NativeLexer must produce
        # exactly Lexer's tokens; changing one side alone breaks that
        # agreement. Needs the same grammar change first (issue #26).
        def whitespace_byte?(byte)
          byte && [32, 9, 10, 13, 12, 11, 0].include?(byte)
        end

        def start_dsc_or_comment
          advance # consume first %
          # Deviation, deliberate: "%%" is recognised as a DSC comment in
          # any context, while the Guide treats DSC comments as
          # document-level lines (guide: docs/syntax/tokens.adoc,
          # "Comments"). It matches the PARG grammar, which captures
          # dsc_comment inside arrays, procedures and dictionaries like at
          # top level, and NativeLexer must produce exactly Lexer's tokens.
          # Needs the same grammar change first (issue #26).
          if peek == 37 # second %
            advance # consume second %
            @state = :dsc
          else
            @state = :comment
          end
        end

        def scan_dsc_body
          start_pos = @position
          start_line = @line
          start_col = @column
          scan_comment_body
          text = @source.byteslice(start_pos, @position - start_pos)
          @tokens << Model::Token.new(:dsc, text, line: start_line,
                                                  column: start_col)
        end

        def scan_comment_body
          advance until eos? || peek == 10 || peek == 13
          @state = :top
        end

        def start_string
          start_line = @line
          start_col = @column
          advance # consume (
          @string_start = { line: start_line, column: start_col, bytes: "".b }
          @string_depth = 1
          @state = :string
        end

        def scan_string_body
          until eos?
            byte = @source.getbyte(@position)
            advance
            case byte
            when 92 # backslash: kept raw, with the byte it escapes
              @string_start[:bytes] << "\\"
              @string_start[:bytes] << advance unless eos?
            when 40 # (
              @string_depth += 1
              @string_start[:bytes] << "("
            when 41 # )
              @string_depth -= 1
              if @string_depth.zero?
                emit_string
                return
              end
              @string_start[:bytes] << ")"
            else
              @string_start[:bytes] << byte
            end
          end
          raise LexError.new("unterminated string literal",
                             source_position: [@string_start[:line],
                                               @string_start[:column]])
        end

        def emit_string
          value = self.class.decode_string(@string_start[:bytes])
          @tokens << Model::Token.new(:string, value,
                                      line: @string_start[:line], column: @string_start[:column])
          @string_start = nil
          @state = :top
        end

        def start_hexstring
          start_line = @line
          start_col = @column
          advance # consume <
          @hex_start = { line: start_line, column: start_col, bytes: +"" }
          @state = :hexstring
        end

        # Hex strings hold hex digits and whitespace only (guide:
        # docs/syntax/tokens.adoc, "Hexadecimal Strings"); any other byte
        # is a syntax error, not a character to drop.
        def scan_hexstring_body
          until eos?
            byte = @source.getbyte(@position)
            case byte
            when 62 # >
              advance
              emit_hexstring
              return
            when 32, 9, 10, 13, 12
              advance
            else
              unless hex_digit_byte?(byte)
                raise LexError.new(
                  "invalid hex digit #{byte.chr.inspect} in a hex string",
                  source_position: [@line, @column],
                )
              end
              advance
              @hex_start[:bytes] << byte.chr
            end
          end
          raise LexError.new("unterminated hex string literal",
                             source_position: [@hex_start[:line],
                                               @hex_start[:column]])
        end

        def hex_digit_byte?(byte)
          (48..57).cover?(byte) || (65..70).cover?(byte) || (97..102).cover?(byte)
        end

        def emit_hexstring
          hex = self.class.decode_hex(@hex_start[:bytes])
          @tokens << Model::Token.new(:hexstring, hex,
                                      line: @hex_start[:line], column: @hex_start[:column])
          @hex_start = nil
          @state = :top
        end

        # A ")" outside a string closes nothing. Every other delimiter is
        # consumed above; this one would reach scan_word_or_number, which
        # consumes no delimiter, and the lexer would never advance.
        def unbalanced_paren!
          raise LexError.new("unbalanced ')' outside a string literal",
                             source_position: [@line, @column])
        end

        def maybe_close_dict
          if peek(1) == 62 # >>
            emit(:dict_close, ">>")
          else
            # The Guide has no lone ">" token: ">" closes a hex string,
            # ">>" closes a dictionary; anywhere else it is a syntax
            # error (guide: docs/syntax/tokens.adoc, "Token Delimiters").
            raise LexError.new("unexpected '>'",
                               source_position: [@line, @column])
          end
        end

        def start_name_with_slash
          start_line = @line
          start_col = @column
          advance
          bytes = +""
          until eos?
            byte = peek
            break if byte.nil? || whitespace_byte?(byte) || delimiter_byte?(byte)

            bytes << byte.chr
            advance
          end
          # Deviation, deliberate: "//x" lexes as an empty literal name
          # followed by "/x", while the Guide makes "//name" an
          # immediately evaluated name (guide: docs/syntax/operators.adoc,
          # "Immediately Evaluated Names"; docs/syntax/tokens.adoc). It
          # matches the PARG grammar's literal_name rule ("the name may be
          # empty: '//x' is an empty literal name followed by '/x'"), and
          # NativeLexer must produce exactly Lexer's tokens; Guide shape
          # also needs an immediate flag on Token and Model::Literals::Name
          # first. Needs the same grammar change first (issue #26).
          @tokens << Model::Token.new(:name, bytes, line: start_line,
                                                    column: start_col, literal: true)
        end

        def delimiter_byte?(byte)
          return false unless byte

          char = byte.chr
          "%()<>{}/[]".include?(char)
        end

        def scan_word_or_number
          start_line = @line
          start_col = @column
          bytes = +""
          until eos?
            byte = peek
            break if byte.nil? || whitespace_byte?(byte) || delimiter_byte?(byte)

            bytes << byte.chr
            advance
          end
          emit_word(bytes, start_line, start_col)
        end

        def emit_word(bytes, line, col)
          type =
            if NUMBER_RE.match?(bytes)
              :number
            else
              :operator
            end
          @tokens << Model::Token.new(type, bytes, line: line, column: col)
          @saw_currentfile = true if bytes == "currentfile"
          return unless @inline_image && @composite_depth.zero? && type == :operator

          extent = @inline_image.extent_at(@tokens.length)
          scan_inline_data(extent) if extent && @saw_currentfile
        end

        def scan_inline_data(extent)
          return unless whitespace_byte?(peek)

          # Only the operator's delimiter is consumed by the scanner. The
          # very first sample may itself be whitespace, NUL or a percent.
          operator_offset = @position - @tokens.last.value.bytesize
          delimiter = advance
          advance if delimiter == 13 && peek == 10
          length = image_data_length(extent)
          data = @source.byteslice(@position, length).b
          token = Model::Token.new(:inline_data, data, line: @line, column: @column)
          @on_data&.call(operator_offset, @position, token)
          @tokens << token
          @position += length
          @line += data.count("\n")
          last_lf = data.rindex("\n")
          @column = last_lf ? length - last_lf : @column + length
        end

        def image_data_length(extent)
          case extent
          in :ascii85
            finish = @source.b.index("~>", @position)
            return finish + 2 - @position if finish
          in [:ascii_hex, size]
            return ascii_hex_length(size)
          in [:hex, size]
            return hex_data_length(size)
          in Integer
            return extent if extent <= @source.bytesize - @position
          end

          raise LexError.new("truncated inline image data", source_position: [@line, @column])
        end

        # ASCIIHexDecode consumes its end marker, including any whitespace
        # before it. Without one, use the declared image size as the boundary.
        def ascii_hex_length(size)
          stream = /\G[0-9a-fA-F\s\x00]*>/.match(@source.b, @position)
          stream ? stream.end(0) - @position : hex_data_length(size)
        end

        # After a short row, plain decimal coordinates such as "0 0 moveto"
        # can look like the missing byte. Zero-padded groups remain samples.
        PATH_COMMAND = /(?<!\S)(?:(?:0|[1-9]\d*)\s+){2}r?(?:move|line)to\b/

        # Count digits in the original bytes, keeping intervening separators
        # and comments. If a line contains code, leave its numeric operands
        # with it. A complete payload may end directly against an operator.
        def hex_data_length(size)
          bytes = @source.b
          remaining = size * 2
          cursor = finish = @position
          while (line = /[^\r\n]+/.match(bytes, cursor))
            cursor = line.end(0)
            break if line[0].start_with?("%%")

            samples = line[0].partition(/(?<!\S)%/).first
            boundary = hex_code_offset(samples, remaining)
            samples = samples.byteslice(0, boundary) if boundary
            samples.scan(/[0-9a-fA-F]+/) do |digits|
              finish = line.begin(0) + Regexp.last_match.end(0)
              remaining -= digits.bytesize
              return finish + remaining - @position if remaining <= 0
            end
            break if boundary
          end
          finish - @position
        end

        # A short image can end partway through a line. Keep the samples
        # before the command, excluding any hex letters in its name (fill,
        # end, etc.). A full image still ends at its declared digit count.
        def hex_code_offset(line, remaining)
          code = line.index(/[g-zG-Z]/)
          return unless code

          path = line.index(PATH_COMMAND)
          return path if path && path < code

          prefix = line.byteslice(0, code)
          word = (prefix.rindex(/\s/) || -1) + 1
          return word if prefix.count("0-9a-fA-F") < remaining
          return word if word < code && operator_at?(line, word)

          code
        end

        # Distinguish a separate operator such as "fill" from a final
        # sample adjacent to the next operator, as in "Fshowpage".
        def operator_at?(line, offset)
          name = line.byteslice(offset..)[/\A[A-Za-z]+\b/]
          name && Model::Vocabulary.entry(name)
        end

        NUMBER_RE = /\A[-+]?(?:\d+\.\d*|\.\d+|\d+)(?:[eE][-+]?\d+)?\z/

        def emit(type, value)
          case type
          when :proc_open, :array_open, :dict_open
            @composite_depth += 1
          when :proc_close, :array_close, :dict_close
            @composite_depth -= 1 if @composite_depth.positive?
          end
          @tokens << Model::Token.new(type, value, line: @line, column: @column)
          value.bytesize.times { advance }
        end
      end
    end
  end
end
