# frozen_string_literal: true

require_relative "../deferred_dsc"

module Eikogram
  module Ps
    module Source
      # Walks a token stream from the Lexer and produces a typed
      # Model::Program. Procedures, arrays, and dictionaries are kept as
      # Model literal nodes; operators are constructed via the
      # Model::Operators registry.
      class AstBuilder
        attr_reader :tokens, :stack, :body, :header, :dict_stack, :recursion_depth

        MAX_PROC_DEPTH = 64

        ATEND_HEADER = /\A(?:BoundingBox|HiResBoundingBox|Pages):\s*\(atend\)\z/

        def initialize(tokens, in_body: false, depth: 0, strict_arrays: false)
          @tokens = tokens
          @strict_arrays = strict_arrays
          @header_boundary = header_boundary unless in_body
          @header_end = in_body ? 0 : (@header_boundary&.line || Float::INFINITY)
          @last_document_token = tokens.last unless in_body
          @stack = OperandStack.new
          @body = []
          @dsc_comments = []
          @delimited_readers = {}.compare_by_identity
          @dict_stack = [{}] # global dictionary
          @header = Model::Program::Header.new
          @recursion_depth = depth
        end

        def self.build(tokens, strict_arrays: false)
          new(tokens, strict_arrays: strict_arrays).build
        end

        def build
          Model::Operators.load_all!
          consume_until(tokens.length)
          DeferredDsc.resolve(@header.comments, @body).each_value do |fields|
            @header = @header.with(**fields)
          end
          Model::Program.new(header: @header, body: @body,
                             dsc_comments: @dsc_comments,
                             delimited_readers: @delimited_readers)
        end

        private

        def consume_until(end_index, terminators: [])
          i = 0
          collected = []
          while i < end_index
            token = tokens[i]
            break if terminators.include?(token&.type)

            i += consume_token(token, collected)
            if token.type == :operator && Lexer::DATA_READERS.include?(token.value)
              record_reader_boundary(i)
            end
          end
          collected
        end

        # When the reader was immediately followed by a delimiter or EOF,
        # adding whitespace would make the lexer consume the next statement.
        def record_reader_boundary(index)
          return unless recursion_depth.zero?
          return if tokens[index]&.type == :inline_data
          return unless InlineImage.new(tokens, end_index: index).extent

          @delimited_readers[@body.last] = true
        end

        # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize, Metrics/CyclomaticComplexity
        def consume_token(token, collected)
          @dsc_target = nil unless token.type == :dsc
          case token.type
          when :number
            node = build_number(token)
            @stack.push(node)
            append_statement(node, collected)
            1
          when :string
            node = Model::Literals::StringLiteral.new(token.value)
            @stack.push(node)
            append_statement(node, collected)
            1
          when :hexstring
            node = Model::Literals::HexLiteral.new(token.value)
            @stack.push(node)
            append_statement(node, collected)
            1
          when :name
            node = Model::Literals::Name.new(token.value,
                                             literal: token.literal || false)
            @stack.push(node)
            append_statement(node, collected)
            1
          when :proc_open
            consume_procedure(after: token_position(token), collected: collected)
          when :proc_close
            raise SyntaxError.new("unbalanced procedure braces",
                                  source_position: token.position)
          when :inline_data
            append_statement(Model::Program::InlineData.new(token.value), collected)
            1
          when :array_open
            consume_array(after: token_position(token), collected: collected)
          when :dict_open
            consume_dict(after: token_position(token), collected: collected)
          when :dsc
            apply_dsc(token, collected)
            1
          # Matched closers are consumed with their opening token.
          when :operator, :array_close, :dict_close
            consume_operator(token, collected)
          else
            1
          end
        end

        # Push a literal onto both the parse stack and the program body.
        # The body is what the visitor walks; the stack is what operator
        # factories pop from.
        def append_statement(node, collected)
          @body << node
          collected << node
        end

        def token_position(token)
          [token.line, token.column]
        end

        def build_number(token)
          raw = token.value
          value = /\A[-+]?\d+\z/.match?(raw) ? raw.to_i : Source.finite_float(raw)
          Model::Literals::Number.new(value)
        end

        # Consume a procedure body. Returns the number of tokens consumed
        # (including the closing brace). The Procedure value is pushed
        # onto the stack AND recorded as a statement on the program body
        # so the renderer can visit it standalone.
        def consume_procedure(after:, collected:)
          start_index = find_index(after)
          body_tokens, end_index = match_braces(start_index + 1)
          body_nodes = sub_build(body_tokens)
          procedure = Model::Literals::Procedure.new(body_nodes)
          @stack.push(procedure)
          append_statement(procedure, collected)
          end_index - start_index + 1
        end

        # Consume a bracketed array literal. Every token between the
        # brackets becomes an element: PostScript's "[ ... ]" is executed
        # marking, so the array must keep operators (e.g. "[ 1 2 add ]")
        # as well as literals, or the program loses information.
        def consume_array(after:, collected:)
          start_index = find_index(after)
          end_index = composite_ends[start_index]
          if @strict_arrays && end_index.nil?
            raise SyntaxError.new("unbalanced array_close",
                                  source_position: tokens[start_index].position)
          end
          return consume_operator(tokens[start_index], collected) unless end_index.is_a?(Integer)

          elements = sub_build(tokens[(start_index + 1)...end_index], collected: collected)
          array = Model::Literals::ArrayLiteral.new(elements)
          @stack.push(array)
          append_statement(array, collected)
          end_index - start_index + 1
        end

        # Pair brackets within each procedure or dictionary. Unpaired brackets
        # are executable names and may operate on a caller's operand stack.
        ArrayScope = Struct.new(:opening, :closer, :pending, :closes_mark) do
          def initialize(opening = nil, closer = nil)
            super(opening, closer, [], false)
          end
        end

        # Count literals and computed operands above [ and each explicit mark.
        # Only apply known stack effects that stay above the current mark.
        class PendingArray
          attr_reader :index

          def initialize(index)
            @index = index
            @depths = [0]
          end

          def push_operand
            @depths[-1] += 1 if @depths.last
          end

          # Yield only when a consumer reaches [ itself.
          def consume_mark
            if @depths.size > 1
              @depths.pop
            else
              @depths[0] = nil
              yield
            end
          end

          def track_operator(keyword, &)
            case keyword
            when "mark" then @depths << 0
            when "cleartomark", "pdfmark" then consume_mark(&)
            when "pop" then pop_operand(&)
            else @depths[-1] = depth_after(Model::Operators[keyword])
            end
          end

          private

          def depth_after(operator)
            depth = @depths.last
            return unless depth && known_arity?(operator)
            return if operator.consumes > depth

            depth - operator.consumes + operator.produces
          end

          def known_arity?(operator)
            return false unless operator&.consumes && operator.produces

            # Registration defaults to 0/0 even for operators with results
            # whose arity is unspecified, such as currentpoint.
            operator.consumes.positive? || operator.produces.positive?
          end

          def pop_operand(&)
            return unless @depths.last

            if @depths.last.zero?
              consume_mark(&)
            else
              @depths[-1] -= 1
            end
          end
        end

        def composite_ends
          @composite_ends ||= index_composites
        end

        def index_composites
          ends = {}
          scopes = [ArrayScope.new]
          tokens.each_with_index do |token, index|
            case token.type
            when :proc_open then scopes << ArrayScope.new(index, :proc_close)
            when :dict_open then scopes << ArrayScope.new(index, :dict_close)
            when :proc_close, :dict_close
              close_scope(token.type, index, scopes, ends)
            when :dsc then next
            else track_array_token(token, scopes.last, ends, index)
            end
          end
          ends
        end

        def close_scope(type, index, scopes, ends)
          scope = scopes.last
          if type == scope.closer
            scopes.pop
            ends[scope.opening] = index
            scopes.last.pending.last&.push_operand
            track_mark(scopes.last, ends) if scope.closes_mark
          elsif type == :dict_close
            # Without a local <<, >> builds a dictionary from a stack mark.
            # Leave the procedure open and any following ] in its body.
            close_dictionary_mark(scope.pending, ends)
          end
        end

        def close_dictionary_mark(pending, ends)
          opening = pending.last
          return unless opening

          opening.consume_mark { ends[pending.pop.index] = :mark }
          pending.last&.push_operand
        end

        def track_array_token(token, scope, ends, index)
          pending = scope.pending
          case token.type
          when :array_open then pending << PendingArray.new(index)
          when :array_close
            if pending.empty?
              scope.closes_mark = true
            else
              pair_brackets(pending, ends, index)
            end
          when :operator then track_array_operator(token.value, scope, ends)
          else pending.last&.push_operand
          end
        end

        # Match the nearest [ first. Only offer its ] to an unmatched outer
        # array when the inner [ looks like a consumed mark and the outer
        # one does not. A later ] always completes the outer array directly.
        def pair_brackets(pending, ends, index)
          opening = pending.pop.index
          outer = pending.last
          outer&.push_operand
          if outer && ends[opening] == :mark && ends[outer.index] != :mark
            ends[outer.index] = index
          end
          ends[opening] = index
        end

        # An executable name can be an alias, so it suffices for grammar
        # validation. Ordinary calculations inside [ ... ] give no reason
        # to move the closing bracket to an earlier opening.
        def track_array_operator(keyword, scope, ends)
          opening = scope.pending.last
          return unless opening

          ends[opening.index] ||= :operator
          opening.track_operator(keyword) { track_mark(scope, ends) }
          if keyword == "exec" && !ends[opening.index].is_a?(Integer)
            ends[opening.index] = :mark
          end
        end

        # A pending opening can only have a provisional closing bracket.
        # A mark consumer after it leaves that bracket with the inner array.
        def track_mark(scope, ends)
          ends[scope.pending.last.index] = :mark if scope.pending.any?
        end

        # Consume an inline dictionary literal. The dictionary is recorded
        # as a statement on the program body (as well as pushed onto the
        # stack) so visitors and level checks see its entries.
        def consume_dict(after:, collected:)
          start_index = find_index(after)
          end_index = composite_ends[start_index]
          unless end_index
            raise SyntaxError.new("unbalanced dict_close",
                                  source_position: tokens[start_index].position)
          end
          entries = {}
          pending_key = nil
          sub_nodes = sub_build(tokens[(start_index + 1)...end_index], collected: collected)
          sub_nodes.each do |node|
            if pending_key
              entries[pending_key] = node
              pending_key = nil
            elsif node.is_a?(Model::Literals::Name) && node.literal?
              pending_key = node.value
            end
          end
          dict = Model::Literals::Dictionary.new(entries, sub_nodes)
          @stack.push(dict)
          append_statement(dict, collected)
          end_index - start_index + 1
        end

        def sub_build(sub_tokens, collected: nil)
          # Build a temporary AstBuilder over a sub-token-stream and
          # harvest its body. The temp builder shares no state with the
          # outer one. Count all composites, including empty ones, before
          # descending.
          if recursion_depth >= MAX_PROC_DEPTH
            raise RecursionLimitError, "composite depth exceeded #{MAX_PROC_DEPTH}"
          end
          return [] if sub_tokens.empty?

          program = AstBuilder.new(sub_tokens, in_body: true,
                                               depth: recursion_depth + 1,
                                               strict_arrays: @strict_arrays).build
          # A composite occupies one statement in the enclosing body.
          program.dsc_comments.each { |comment| append_dsc(comment.text) }
          return program.body unless collected

          # Keep DSC metadata next to the literal without passing it as an operand.
          markers, values = program.body.partition do |node|
            node.is_a?(Model::Program::DSCMarker)
          end
          markers.each { |marker| append_statement(marker, collected) }
          values
        end

        def find_index(line_col)
          line, col = line_col
          tokens.each_with_index do |tok, idx|
            return idx if tok.line == line && tok.column == col
          end
          tokens.length
        end

        def match_braces(start_index)
          depth = 1
          i = start_index
          while i < tokens.length
            tok = tokens[i]
            if tok.type == :proc_open
              depth += 1
            elsif tok.type == :proc_close
              depth -= 1
              return [tokens[start_index...i], i] if depth.zero?
            end
            i += 1
          end
          raise SyntaxError.new("unbalanced procedure braces",
                                source_position: token_position(tokens[start_index - 1]))
        end

        def consume_operator(token, collected)
          keyword = token.value

          # Resolve user-defined names to InvokeProcedure.
          if (proc_value = lookup_user_definition(keyword)) && proc_value.is_a?(Model::Literals::Procedure)
            inv = Model::InvokeProcedure.new(name: keyword, procedure: proc_value)
            @body << inv
            collected << inv
            return 1
          end

          operator_class = Model::Operators[keyword]
          unless operator_class
            unknown = Model::UnknownOperator.new(keyword: keyword)
            @body << unknown
            collected << unknown
            return 1
          end

          operator = operator_class.from_operands(@stack)
          return 1 if operator.nil?

          # Reflect the runtime stack shape: push a +Computed+ sentinel
          # for each value the operator would have produced at runtime.
          # This lets chained operators (findfont ... scalefont, add +
          # mul, etc.) parse cleanly even though their intermediate
          # results aren't yet known.
          operator.class.produces.to_i.times do
            @stack.push(Model::Computed.new(operator_keyword: keyword))
          end

          @body << operator
          collected << operator
          apply_side_effects(operator)
          1
        end

        # When a `def` operator is constructed, capture the binding into
        # the active dictionary so subsequent operator tokens can resolve
        # to InvokeProcedure.
        def apply_side_effects(operator)
          case operator
          when Model::Operators::Dictionary::Def
            @dict_stack.last[operator.key.to_s.delete_prefix("/")] =
              operator.value
          end
        end

        def lookup_user_definition(name)
          @dict_stack.reverse_each do |dict|
            return dict[name] if dict.key?(name)
          end
          nil
        end

        # Section markers are a fallback when the outer header omits EndComments.
        def header_boundary
          inferred = nil
          depth = 0
          boundary = each_leading_dsc do |token, text|
            case text
            when "EndComments" then return token if depth.zero?
            when "Trailer" then inferred ||= token
            when /\ABeginDocument:/
              inferred ||= token
              depth += 1
            when "EndDocument" then depth = [depth - 1, 0].max
            end
          end
          inferred || boundary
        end

        # Return the token that ends the initial run of comments, if any.
        def each_leading_dsc
          tokens.each do |token|
            return token unless token.type == :dsc && token.value.valid_encoding?

            text = token.value.strip
            return token if text == "EOF"

            yield token, text
          end
          nil
        end

        def document_delimiter?(token)
          # The serializer supplies the canonical document terminator.
          (token.equal?(@last_document_token) && token.value == "EOF") ||
            (token.equal?(@header_boundary) && token.value.strip == "EndComments")
        end

        def append_dsc(text)
          @dsc_comments << Model::Program::DscComment.new(
            text: text, body_index: @body.size,
          )
        end

        def apply_dsc(token, collected)
          unless token.value.valid_encoding?
            raise Eikogram::Ps::SyntaxError.new("invalid encoding in DSC comment",
                                                        source_position: token_position(token))
          end

          append_dsc("%%#{token.value}")
          return @dsc_target = nil if document_delimiter?(token)

          @dsc_target = nil unless @dsc_line && token.line == @dsc_line + 1
          @dsc_line = token.line

          if token.line < @header_end
            apply_header_comment(token.value.strip)
          else
            apply_body_comment(token.value, collected)
          end
        end

        def apply_header_comment(text)
          return apply_dsc_continuation(text) if text.start_with?("+")

          @dsc_target = nil
          keyword, separator, value = text.partition(":")
          keyword = keyword.strip
          value = separator.empty? ? nil : value.strip
          if (field = Model::Program::Header::RESOURCE_FIELDS[keyword])
            @dsc_target = field
            @header = @header.with(field => dsc_items(field, value.to_s))
          else
            apply_dsc_header(text, keyword, value)
          end
        end

        def apply_body_comment(raw, collected)
          text = raw.strip
          if text.start_with?("+") && @dsc_target.is_a?(Model::Program::DSCMarker)
            @dsc_target = @dsc_target.class.new("#{@dsc_target.text}\n%%#{raw}")
            @body[-1] = collected[-1] = @dsc_target
          else
            @dsc_target = body_marker_class(text.partition(":").first.rstrip).new(raw)
            append_statement(@dsc_target, collected)
          end
        end

        def body_marker_class(keyword)
          case keyword
          when "Page" then Model::Program::Page
          when *Model::Program::Section::KEYWORDS, Model::Program::Section::BOUNDARY
            Model::Program::Section
          else Model::Program::DSCMarker
          end
        end

        # Keep parenthesized DSC names (for example custom colors) as one item,
        # including their quoting, so joining the list remains lossless.
        def dsc_list(value)
          value.scan(/\((?:\\.|[^()\n]|\g<0>)*\)|[^\s()]+/)
        end

        def dsc_items(field, value)
          items = dsc_list(value)
          return items unless field == :document_needed_resources

          type, *names = items
          return [] unless type
          return [[type]] if names.empty?

          names.each_slice(type == "procset" ? 3 : 1).map do |parts|
            [type, *parts]
          end
        end

        def apply_dsc_continuation(text)
          value = text.delete_prefix("+").strip
          case @dsc_target
          when Symbol
            previous = @header.public_send(@dsc_target)
            continued = if previous.is_a?(Array)
                          previous + dsc_items(@dsc_target, value)
                        else
                          "#{previous}\n#{value}"
                        end
            @header = @header.with(@dsc_target => continued)
          when Integer
            comments = @header.comments.dup
            keyword, previous = comments[@dsc_target]
            comments[@dsc_target] = [keyword, "#{previous}\n#{value}"]
            @header = @header.with(comments: comments,
                                   custom: @header.custom.merge(text => true))
          else
            @header = @header.with(comments: @header.comments + [["+", value]],
                                   custom: @header.custom.merge(text => true))
          end
        end

        def apply_dsc_header(text, keyword, value)
          if (fields = DeferredDsc.numeric_fields(text))
            @header = @header.with(**fields)
            return
          end

          case text
          when /\A(?:Title|Creator|CreationDate):/
            @dsc_target = Model::Program::Header::TEXT_FIELDS.fetch(keyword)
            @header = @header.with(@dsc_target => value)
          when /\ALanguageLevel:\s*(\d+)\z/
            @header = @header.with(language_level: ::Regexp.last_match(1).to_i)
          when ATEND_HEADER
            # Deferred to the trailer, whose value then sets the field. The
            # comment stays so the serializer can write the (atend) form back.
            @header = @header.with(comments: @header.comments + [[keyword, value]])
          else
            @dsc_target = @header.comments.length unless value.nil?
            @header = @header.with(comments: @header.comments + [[keyword, value]],
                                   custom: @header.custom.merge(text => true))
          end
        end
      end
    end
  end
end
