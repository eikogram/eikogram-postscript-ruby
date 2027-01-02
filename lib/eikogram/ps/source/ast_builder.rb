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

        SETUP_OPERATORS = %w[
          begin end currentdict dict def load put get undef pop dup exch index copy
        ].freeze
        private_constant :SETUP_OPERATORS

        ATEND_HEADER = /\A(?:BoundingBox|HiResBoundingBox|Pages):\s*\(atend\)\z/

        def initialize(tokens, in_body: false, depth: 0, reader_boundaries: nil,
                       stack: OperandStack.new(token_count: tokens.length))
          @tokens = tokens
          @header_boundary = header_boundary unless in_body
          @header_end = in_body ? 0 : (@header_boundary&.line || Float::INFINITY)
          @last_document_token = tokens.last unless in_body
          @stack = stack
          @body = []
          @dsc_comments = []
          @delimited_readers = {}.compare_by_identity
          @reader_boundaries = in_body ? reader_boundaries : @delimited_readers
          @permanent_dicts = { "systemdict" => {}, "userdict" => {} }
          @dict_stack = @permanent_dicts.values
          @dictionary_refs = {}.compare_by_identity
          @header = Model::Program::Header.new
          @recursion_depth = depth
        end

        def self.build(tokens)
          new(tokens).build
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
          return unless @reader_boundaries
          return if tokens[index]&.type == :inline_data
          return unless InlineImage.new(tokens, end_index: index).extent

          @reader_boundaries[@body.last] = true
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
          end_index = @composite_ends[start_index]
          unless end_index
            raise SyntaxError.new("unbalanced procedure braces",
                                  source_position: tokens[start_index].position)
          end
          body_nodes = sub_build(tokens[(start_index + 1)...end_index])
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
          end_index = @composite_ends[start_index]
          return consume_operator(tokens[start_index], collected) unless end_index

          operands = @stack.nested
          elements = sub_build(tokens[(start_index + 1)...end_index],
                               collected: collected, stack: operands,
                               reader_boundaries: @reader_boundaries)
          array = Model::Literals::ArrayLiteral.new(elements)
          @stack.push_array(array, operands.to_a)
          append_statement(array, collected)
          end_index - start_index + 1
        end

        def find_index(line_col)
          index_composites unless @positions
          @positions.fetch(line_col, tokens.length)
        end

        # Pair delimiters as written. The model records source structure
        # without guessing which mark an operator consumes at runtime.
        # Each { or << starts a stack of [ openers above its own index.
        def index_composites
          @positions = {}
          @composite_ends = {}
          scopes = [[]]
          tokens.each_with_index do |token, index|
            @positions[token_position(token)] = index
            case token.type
            when :proc_open, :dict_open then scopes << [index]
            when :array_open then scopes.last << index
            when :array_close
              top = scopes.last.last
              @composite_ends[scopes.last.pop] = index if top && tokens[top].type == :array_open
            when :dict_close, :proc_close
              opening = close_scope(scopes, token.type)
              @composite_ends[opening] = index if opening
            end
          end
        end

        def close_scope(scopes, type)
          while scopes.size > 1
            opening = scopes.last.first
            if type == :dict_close && tokens[opening].type == :proc_open
              return nil
            end

            scopes.pop
            return opening if type == :dict_close || tokens[opening].type == :proc_open
          end
          nil
        end

        # Consume an inline dictionary literal. The dictionary is recorded
        # as a statement on the program body (as well as pushed onto the
        # stack) so visitors and level checks see its entries.
        def consume_dict(after:, collected:)
          start_index = find_index(after)
          end_index = @composite_ends[start_index]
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

        def sub_build(sub_tokens, collected: nil, reader_boundaries: nil,
                      stack: @stack.nested)
          # Only arrays inherit the enclosing reader boundaries, matching
          # the lexer's handling of procedures and dictionaries.
          # Count all composites, including empty ones, before descending.
          if recursion_depth >= MAX_PROC_DEPTH
            raise RecursionLimitError, "composite depth exceeded #{MAX_PROC_DEPTH}"
          end
          return [] if sub_tokens.empty?

          program = AstBuilder.new(sub_tokens, in_body: true,
                                               stack: stack,
                                               depth: recursion_depth + 1,
                                               reader_boundaries: reader_boundaries).build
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

        def consume_operator(token, collected)
          keyword = token.value

          # Resolve user-defined names to InvokeProcedure.
          value = lookup_value(keyword)
          if value.is_a?(Model::Literals::Procedure)
            inv = Model::InvokeProcedure.new(name: keyword, procedure: value)
            append_statement(inv, collected)
            apply_procedure(value)
            return 1
          end

          operator_class = Model::Operators[keyword]
          if value || !operator_class
            @stack.push(value) if value
            unknown = Model::UnknownOperator.new(keyword: keyword)
            append_statement(unknown, collected)
            return 1
          end

          operator = apply_operator(operator_class)
          append_statement(operator, collected) if operator
          1
        end

        def apply_operator(operator_class)
          operator = operator_class.from_operands(@stack)
          return unless operator

          operator.push_results(@stack)
          apply_side_effects(operator)
          operator
        end

        # Rebuild operands in the caller's scope for straight-line dictionary
        # and stack procedures. Never append their statements a second time,
        # follow recursive calls, or try to execute arbitrary PostScript.
        def apply_procedure(procedure)
          return unless procedure.is_a?(Model::Literals::Procedure)
          return unless setup_procedure?(procedure)

          # An unresolved call may consume earlier operands. Leave the whole
          # procedure opaque instead of replaying just the pushes before it.
          return if procedure.any? { |node| unresolved_call?(node) }

          procedure.each do |node|
            case node
            when Model::UnknownOperator
              @stack.push(lookup_value(node.keyword))
            when Model::Operator then apply_operator(node.class)
            else @stack.push(node)
            end
          end
        end

        def unresolved_call?(node)
          return false unless node.is_a?(Model::UnknownOperator)

          value = lookup_value(node.keyword)
          value.nil? || value.is_a?(Model::Literals::Procedure)
        end

        def setup_procedure?(procedure)
          @setup_procedures ||= {}.compare_by_identity
          @setup_procedures.fetch(procedure) do
            @setup_procedures[procedure] = procedure.all? do |node|
              !node.is_a?(Model::Operator) ||
                node.is_a?(Model::UnknownOperator) ||
                SETUP_OPERATORS.include?(node.keyword)
            end
          end
        end

        # Keep mutable bindings out of the AST. A currentdict or where
        # result can still refer to its dictionary after begin or end.
        def apply_side_effects(operator)
          case operator
          when Model::Operators::Dictionary::Dict
            @dictionary_refs[@stack.peek] = {}
          when Model::Operators::Dictionary::Begin
            @dict_stack << bindings_for(operator.dict)
          when Model::Operators::Dictionary::End
            @dict_stack.pop if @dict_stack.size > @permanent_dicts.size
          when Model::Operators::Dictionary::Currentdict
            @dictionary_refs[@stack.peek] = @dict_stack.last
          when Model::Operators::Dictionary::Def
            @dict_stack.last[dictionary_key(operator.key)] = operator.value
          when Model::Operators::Dictionary::Load
            replace_result(lookup_value(dictionary_key(operator.key)))
          when Model::Operators::Dictionary::Undef
            bindings_for(operator.dict).delete(dictionary_key(operator.key))
          when Model::Operators::Dictionary::Where
            push_lookup(dictionary_key(operator.key))
          when Model::Operators::Container::Get
            replace_result(collection_value(operator.operand, operator.key))
          when Model::Operators::Stack::Copy
            copy_dictionary(operator.source, operator.destination)
          when Model::Operators::ControlFlow::Exec
            apply_exec(operator.operand)
          when Model::Operators::Container::Put
            return unless dictionary_reference?(operator.operand)

            dict = bindings_for(operator.operand)
            dict[dictionary_key(operator.key)] = operator.value
          when Model::Operators::ControlFlow::If
            apply_branch(operator.condition, operator.body)
          when Model::Operators::ControlFlow::Ifelse
            apply_branch(operator.condition, operator.if_body,
                         operator.else_body)
          end
        end

        # The source operator stays in the AST. Replace its computed stack
        # placeholder only when the referenced value is known.
        def replace_result(value)
          return if value.nil?

          @stack.pop
          @stack.push(value)
        end

        def collection_value(collection, key)
          if dictionary_reference?(collection)
            return bindings_for(collection)[dictionary_key(key)]
          end

          values = @stack.array_values(collection)
          index = Model::Computed.integer(key)
          values[index] if values && index&.between?(0, values.length - 1)
        end

        def copy_dictionary(source, destination)
          return unless dictionary_reference?(source) &&
            dictionary_reference?(destination)

          entries = bindings_for(source)
          target = bindings_for(destination)
          growth = entries.each_key.count { |key| !target.key?(key) }
          @stack.reserve_expansion(growth)
          target.merge!(entries)
          replace_result(destination)
        end

        def apply_exec(operand)
          if operand.is_a?(Model::Literals::Name) && operand.executable?
            operand = lookup_value(operand.value)
          end
          if operand.is_a?(Model::Literals::Procedure)
            apply_procedure(operand)
          elsif operand
            @stack.push(operand)
          end
        end

        def apply_branch(condition, if_body, else_body = nil)
          return unless condition.is_a?(Model::Computed)

          case condition.operator_keyword
          when "true" then apply_procedure(if_body)
          when "false" then apply_procedure(else_body)
          end
        end

        def dictionary_reference?(value)
          @dictionary_refs.key?(value) || value.is_a?(Model::Literals::Dictionary)
        end

        def bindings_for(reference)
          @dictionary_refs[reference] ||= begin
            reference.is_a?(Model::Literals::Dictionary) ? reference.entries.dup : {}
          end
        end

        def lookup_value(key)
          dict = defining_dictionary(key)
          return dict.fetch(key) if dict
          return unless @permanent_dicts.key?(key)

          @permanent_refs ||= {}
          @permanent_refs[key] ||= begin
            reference = Model::Computed.new(operator_keyword: key)
            @dictionary_refs[reference] = @permanent_dicts.fetch(key)
            reference
          end
        end

        def dictionary_key(key)
          case key
          when Model::Literals::Name then key.value
          when Model::Literals::StringLiteral, Model::Literals::HexLiteral
            key.bytes
          else key
          end
        end

        def defining_dictionary(name)
          @dict_stack.reverse_each.find { |dict| dict.key?(name) }
        end

        def push_lookup(key)
          dict = defining_dictionary(key)
          if !dict && Model::Vocabulary.entry(key)
            dict = @permanent_dicts.fetch("systemdict")
          end
          if dict
            reference = Model::Computed.new(operator_keyword: "where")
            @dictionary_refs[reference] = dict
            @stack.push(reference)
            @stack.push(Model::Computed.new(operator_keyword: "true"))
          else
            @stack.push(Model::Computed.new(operator_keyword: "false"))
          end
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
