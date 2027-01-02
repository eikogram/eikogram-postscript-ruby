# frozen_string_literal: true

require_relative "deferred_dsc"

module Eikogram
  module Ps
    # Model::Program -> PostScript source text. Walks the program's
    # header (DSC comments) and body (Model records), emitting each as
    # PS source. Used by the SVG -> PS direction and by tests.
    # Canonical dictionary order is source (insertion) order for both
    # statement-level and inline dictionaries.
    #
    # OCP: adding serialization for a new operator class means adding
    # one +emit_<keyword>+ method (or falling through to the default
    # keyword+operands emitter). No switch edits.
    class Serializer
      DEFAULT_LANGUAGE_LEVEL = 3
      DEFAULT_CREATOR = "Eikogram::Ps"

      def self.call(program, eps: false, creator: DEFAULT_CREATOR, canonical: false, **_options)
        new(program, eps: eps, creator: creator, canonical: canonical).call
      end

      attr_reader :program, :eps, :creator

      def initialize(program, eps:, creator:, canonical: false)
        unless program.is_a?(Model::Program)
          raise ArgumentError,
                "program must be a Model::Program"
        end

        @program = program
        @eps = eps
        @creator = creator
        @canonical = canonical
      end

      def call
        buffer = String.new(capacity: 4096, encoding: Encoding::BINARY)
        emit_header(buffer)
        eof = closing_eof
        showpage = !body_has_showpage?
        emit_body(buffer, showpage_before: showpage ? eof : nil)
        unless eof
          buffer << "showpage\n" if showpage
          buffer << "%%EOF\n"
        end
        # Hand-built programs can also supply UTF-8 names.
        buffer.force_encoding(Encoding::BINARY)
      end

      def closing_eof
        last = program.body.last
        return unless last.is_a?(Model::Program::DSCMarker)

        last if last.keyword == "EOF" && last.value.nil?
      end
      private :closing_eof

      # Returns true if the program body already contains a +showpage+
      # operator, so the serializer doesn't append a duplicate.
      def body_has_showpage?
        program.body.any?(Model::Operators::Device::Showpage)
      end

      # All methods below this point are public. They are intentionally
      # exposed (prefixed +emit_+) so dispatch can reach them via
      # +method_defined?+ without +respond_to?+.
      def emit_header(buffer)
        buffer << "%!PS-Adobe-#{DEFAULT_LANGUAGE_LEVEL}.0"
        buffer << " EPSF-3.0" if eps
        buffer << "\n"
        header_creator = creator == DEFAULT_CREATOR ? program.header.creator || creator : creator
        emit_dsc_text(buffer, "Creator", header_creator)
        %w[BoundingBox HiResBoundingBox].each do |keyword|
          value = typed_dsc_value(keyword)
          buffer << "%%#{keyword}: #{value}\n" if value
        end
        Model::Program::Header::TEXT_FIELDS.each do |keyword, field|
          next if field == :creator
          next if @canonical && field == :creation_date

          value = program.header.public_send(field)
          emit_dsc_text(buffer, keyword, value) if value
        end
        pages = typed_dsc_value("Pages")
        buffer << "%%Pages: #{pages}\n" if pages
        buffer << "%%LanguageLevel: #{program.header.language_level || DEFAULT_LANGUAGE_LEVEL}\n"
        emit_header_comments(buffer)
        buffer << "%%EndComments\n"
      end

      def emit_header_comments(buffer)
        Model::Program::Header::RESOURCE_FIELDS.each do |keyword, field|
          items = program.header.public_send(field)
          next if items.empty?

          if field == :document_needed_resources
            emit_needed_resources(buffer, keyword, items)
          else
            emit_dsc_list(buffer, "%%#{keyword}:", items)
          end
        end
        orphan_safe = false
        omit_date = false
        program.header.comments.each do |keyword, value|
          # Colon-less header comments have separate %%+ entries.
          omit_date = omit_creation_date?(keyword) unless keyword == "+"
          next if omit_date
          next if value == "(atend)" && resolved_dsc_value?(keyword) && !deferred_to_trailer?(keyword)

          if keyword == "+"
            # A colon-less comment or another orphan cannot absorb this line.
            buffer << "\n" unless orphan_safe
            buffer << "%%+ #{value}\n".b
          elsif value.nil?
            buffer << "%%#{keyword}\n".b
          else
            emit_dsc_text(buffer, keyword, value)
          end
          orphan_safe = keyword == "+" || value.nil?
        end
      end

      def omit_creation_date?(keyword)
        @canonical && /\ACreationDate(?:[ \t]|\z)/.match?(keyword)
      end
      private :omit_creation_date?

      def emit_dsc_text(buffer, keyword, value)
        # Each line break becomes a %%+ continuation, so no raw CR or LF
        # can end the comment early.
        first, *continuations = value.to_s.split(/\r\n|[\r\n]/, -1)
        # Keep DSC bytes compatible with binary PostScript names.
        buffer << "%%#{keyword}: #{first}\n".b
        continuations.each { |line| buffer << "%%+ #{line}\n".b }
      end
      private :emit_dsc_text

      def emit_needed_resources(buffer, keyword, resources)
        prefix = "%%#{keyword}:"
        # Older callers may still supply the tokens of a single resource line.
        resources = [resources] unless resources.first.is_a?(Array)
        resources.chunk(&:first).each do |type, entries|
          items = entries.filter_map { |entry| entry.drop(1).join(" ") if entry.length > 1 }
          emit_dsc_list(buffer, prefix, items, type: type)
          prefix = "%%+"
        end
      end
      private :emit_needed_resources

      def emit_dsc_list(buffer, prefix, items, type: nil)
        continuation = ["%%+", type].compact.join(" ")
        initial = [prefix, type].compact.join(" ")
        line = initial.dup
        items.each do |item|
          if line != continuation && line.bytesize + 1 + item.bytesize > 255
            buffer << (line == initial ? prefix : line).b << "\n"
            line = continuation.dup
          end
          line << " " << item
        end
        buffer << line.b << "\n"
      end
      private :emit_dsc_list

      def resolved_dsc_value?(keyword)
        case keyword
        when "Pages" then !program.header.page_count.nil?
        when "BoundingBox" then !Array(program.header.bounding_box).empty?
        when "HiResBoundingBox"
          !Array(program.header.hires_bounding_box).empty?
        else false
        end
      end
      private :resolved_dsc_value?

      # Only format values that will be written in the header.
      def typed_dsc_value(keyword)
        return if deferred_to_trailer?(keyword)

        header = program.header
        case keyword
        when "Pages"
          [header.page_count, header.pages].compact.join(" ") if header.page_count
        when "BoundingBox", "HiResBoundingBox"
          box = keyword == "BoundingBox" ? header.bounding_box : header.hires_bounding_box
          box.map { |v| FormatNumber.call(v) }.join(" ") if box && !box.empty?
        end
      end
      private :typed_dsc_value

      # Compare the parsed numbers before FormatNumber rounds or normalizes them.
      def deferred_to_trailer?(keyword)
        @trailer_values ||= DeferredDsc.resolve(program.header.comments, program.body)
        fields = @trailer_values[keyword]
        fields&.all? { |field, value| program.header.public_send(field) == value }
      end
      private :deferred_to_trailer?

      def emit_body(buffer, showpage_before: nil)
        program.body.each_with_index do |statement, index|
          buffer << "showpage\n" if statement.equal?(showpage_before)
          if program.delimited_reader?(statement)
            buffer << statement.keyword << reader_separator(program.body[index + 1])
          else
            emit_statement(statement, buffer)
          end
        end
      end

      # Keep a following delimiter adjacent to its reader. If an ordinary
      # comment was dropped or the reader ended the source, an empty comment
      # supplies the delimiter without starting a payload.
      def reader_separator(statement)
        case statement
        when Model::Program::InlineData then "\n"
        when Model::Literals::Name then statement.literal? ? "" : "%\n"
        when Model::Literals::StringLiteral, Model::Literals::HexLiteral,
             Model::Literals::ArrayLiteral, Model::Literals::Dictionary,
             Model::Literals::Procedure then ""
        else "%\n"
        end
      end
      private :reader_separator

      def emit_statement(statement, buffer)
        case statement
        when Model::Program::InlineData
          buffer.force_encoding(Encoding::BINARY) << statement.bytes << "\n"
        when Model::Program::DSCMarker
          emit_body_marker(statement, buffer)
        when Model::Literals::Number
          buffer << FormatNumber.call(statement.value) << "\n"
        when Model::Literals::Name
          prefix = statement.literal? ? "/" : ""
          buffer << prefix << statement.value << "\n"
        when Model::Literals::StringLiteral
          buffer << escape_string(statement.value) << "\n"
        when Model::Literals::HexLiteral
          buffer << "<" << statement.value << ">\n"
        when Model::Literals::ArrayLiteral
          emit_inline_composite(statement, buffer)
          buffer << "\n"
        when Model::Literals::Procedure
          emit_procedure(statement, buffer)
        when Model::Literals::Dictionary
          emit_dictionary(statement, buffer)
        when Model::Operator
          emit_operator(statement, buffer)
        when Model::UnknownOperator
          buffer << statement.keyword << "\n"
        when Model::InvokeProcedure
          buffer << statement.name << "\n"
        end
      end

      def emit_procedure(statement, buffer)
        buffer << "{\n"
        statement.body.each { |s| emit_statement(s, buffer) }
        buffer << "}\n"
      end

      def emit_dictionary(statement, buffer)
        buffer << "<<\n"
        statement.elements.each_slice(2) do |first, second|
          emit_inline(first, buffer)
          if second
            buffer << " "
            emit_inline(second, buffer)
          end
          buffer << "\n"
        end
        buffer << ">>\n"
      end

      def emit_body_marker(statement, buffer)
        return if omit_creation_date?(statement.keyword)

        # Keep an orphan continuation detached after whitespace is normalized.
        buffer << "\n" if statement.text.lstrip.start_with?("+")
        buffer << "%%" << statement.text.b << "\n"
      end
      private :emit_body_marker

      # Inline form for nodes nested inside an array, dictionary or
      # procedure: composites recurse, operators and name references
      # emit their keyword. Covers every node the AstBuilder can place
      # in a composite, so round-trips lose nothing.
      def emit_inline(statement, buffer)
        case statement
        when Model::Program::InlineData
          buffer.force_encoding(Encoding::BINARY) << statement.bytes
        when Model::Program::DSCMarker
          buffer << "\n"
          emit_body_marker(statement, buffer)
        when Model::Literals::Number
          buffer << FormatNumber.call(statement.value)
        when Model::Literals::Name
          buffer << (statement.literal? ? "/" : "") << statement.value
        when Model::Literals::StringLiteral
          buffer << escape_string(statement.value)
        when Model::Literals::HexLiteral
          buffer << "<" << statement.value << ">"
        when Model::Literals::ArrayLiteral, Model::Literals::Dictionary,
             Model::Literals::Procedure
          emit_inline_composite(statement, buffer)
        when Model::InvokeProcedure
          buffer << statement.name
        when Model::Operator, Model::UnknownOperator
          buffer << statement.keyword
        else
          raise SerializeError, "cannot serialize #{statement.class} inline"
        end
      end

      # Bracketed composites nest: elements recurse through emit_inline.
      def emit_inline_composite(statement, buffer)
        case statement
        when Model::Literals::ArrayLiteral, Model::Literals::Dictionary
          dictionary = statement.is_a?(Model::Literals::Dictionary)
          buffer << (dictionary ? "<< " : "[ ")
          statement.elements.each_with_index do |element, index|
            emit_inline(element, buffer)
            following = statement.elements[index + 1]
            if program.delimited_reader?(element) || following.is_a?(Model::Program::InlineData)
              buffer << reader_separator(following)
            else
              buffer << " "
            end
          end
          buffer << (dictionary ? ">>" : "]")
        when Model::Literals::Procedure
          buffer << "{ "
          statement.body.each do |inner|
            emit_inline(inner, buffer)
            buffer << " "
          end
          buffer << "}"
        end
      end

      # Dispatch: just emit the keyword. Operands are already in the
      # program body as separate literal statements (added by the
      # AstBuilder). This keeps round-trip idempotent: serialized
      # output re-parses to an identical AST.
      def emit_operator(operator, buffer)
        buffer << operator.keyword << "\n"
      end

      # Path
      def escape_string(text)
        escaped = text.to_s.b.each_byte.map { |byte| escape_byte(byte) }.join
        "(#{escaped})"
      end

      ESCAPES = {
        0x0A => '\\n', 0x0D => '\\r', 0x09 => '\\t',
        0x28 => '\\(', 0x29 => '\\)', 0x5C => '\\\\'
      }.freeze
      private_constant :ESCAPES

      def escape_byte(byte)
        ESCAPES[byte] ||
          (byte.between?(0x20, 0x7E) ? byte.chr : format("\\%03o", byte))
      end
    end
  end
end
