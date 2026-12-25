# frozen_string_literal: true

require "strscan"

module Eikogram
  module Postscript
    # Static font declarations in a parsed program; does not execute PostScript
    # or resolve computed names. Procedures are inspected whether called or not.
    #
    # FontInventory.call(program) returns frozen entries, sorted by name.
    # classification is :embedded, :referenced or :"standard-14" (an unembedded
    # standard font). font_type and cid_font_type retain the declared numbers,
    # or nil when unknown. Embedding takes precedence over references.
    # encoding is a FontEncoding for a statically known simple-font vector,
    # or nil for unresolvable or absent encodings.
    #
    # Resource boundaries supply names for otherwise anonymous dictionaries.
    #
    # kind is :font, :cidfont or :cmap. CMap resources are recorded from
    # %%BeginResource: CMap, needed CMap lines and /X /CMap findresource.
    # composefont records a Type 0 font (font_type 0) with its cmap name and
    # descendant CIDFont names. A FontSetInit "/Name length StartData" is an
    # embedded CFF font (font_type 2).
    class FontInventory
      STANDARD_14 = %w[
        Courier Courier-Bold Courier-Oblique Courier-BoldOblique
        Helvetica Helvetica-Bold Helvetica-Oblique Helvetica-BoldOblique
        Times-Roman Times-Bold Times-Italic Times-BoldItalic Symbol ZapfDingbats
      ].freeze

      Entry = Struct.new(:name, :kind, :classification, :font_type,
                         :cid_font_type, :cmap, :usecmap, :descendants,
                         :encoding, keyword_init: true)

      RESOURCE_KINDS = { "font" => :font, "CIDFont" => :cidfont,
                         "CMap" => :cmap }.freeze
      CATEGORIES = { "Font" => :font, "CIDFont" => :cidfont,
                     "CMap" => :cmap }.freeze
      BEGIN_RESOURCE = /%%BeginResource:\s*(font|CIDFont|CMap)\s+/
      NEEDED_KIND = /(font|CIDFont|CMap)(?=\s)/
      private_constant :BEGIN_RESOURCE, :NEEDED_KIND

      def self.call(program)
        new(program).call
      end

      def initialize(program)
        @program = program
        @fonts = {}
      end

      def call
        scan_program
        @fonts.values.sort_by(&:name).each do |entry|
          entry.encoding = entry.encoding&.value
          entry.freeze
        end.freeze
      end

      private

      def record(name, embedded: false, kind: nil, **attributes)
        return if name.to_s.empty?

        entry = @fonts[name] ||= new_entry(name)
        entry.classification = :embedded if embedded
        # A definition can replace a known encoding with nil. References
        # omit the keyword and leave the current definition intact.
        if attributes.key?(:encoding)
          entry.encoding = attributes.delete(:encoding)
        end
        update_entry(entry, kind, **attributes)
      end

      def update_entry(entry, kind, descendants: [], **attributes)
        kind = :cidfont if attributes[:cid_font_type]
        entry.kind = kind if kind && kind != :font
        attributes.compact.each { |key, value| entry[key] = value.dup.freeze }
        entry.descendants = (entry.descendants + descendants).uniq.freeze
      end

      def new_entry(name)
        classification =
          STANDARD_14.include?(name) ? :'standard-14' : :referenced
        Entry.new(
          name: name.dup.freeze,
          kind: :font,
          classification: classification,
          descendants: [].freeze,
        )
      end

      # Only resource boundaries split a sequence. Other DSC comments may
      # appear between an operator and its operands.
      def scan_program
        resources = []
        bindings = {}
        start = 0
        each_resource_boundary do |position, text|
          scan_sequence(@program.body[start...position], resources.last,
                        bindings: bindings, fonts: @fonts)
          # Keep named arrays, never the preceding font's own dictionary fields.
          bindings.keep_if do |key, value|
            key != "Encoding" && value.is_a?(EncodingArray)
          end
          start = position
          update_resources(resources, text)
        end
        scan_sequence(@program.body[start..], resources.last,
                      bindings: bindings, fonts: @fonts)
      end

      def each_resource_boundary
        needed_at = nil
        @program.dsc_comments.each do |comment|
          text = comment.text.strip
          needed_at = scan_needed(text, comment.body_index, needed_at)
          next unless text.match?(/\A%%(?:Begin|End)(?:Resource|Font)\b/)

          yield comment.body_index, text
        end
      end

      def scan_needed(text, position, needed_at)
        case text
        when /\A%%DocumentNeededResources:\s*(.*)\z/
          needed_resources(Regexp.last_match(1))
          position
        when /\A%%\+\s*(.*)\z/
          return unless position == needed_at

          needed_resources(Regexp.last_match(1))
          position
        end
      end

      def update_resources(resources, text)
        if text.start_with?("%%End")
          resources.pop
        else
          kind, name = embedded_font_name(text)
          resources << name
          record(name, embedded: true, kind: kind)
        end
      end

      def embedded_font_name(text)
        fields = StringScanner.new(text)
        kind = :font
        if fields.skip(BEGIN_RESOURCE)
          kind = RESOURCE_KINDS.fetch(fields[1])
        else
          return unless fields.skip(/%%BeginFont:\s*/)
        end

        [kind, dsc_name(fields)]
      end

      def needed_resources(text)
        fields = StringScanner.new(text)
        return unless fields.skip(NEEDED_KIND)

        kind = RESOURCE_KINDS.fetch(fields[1])
        while fields.skip(/\s+/)
          name = dsc_name(fields)
          break unless name

          record(name, kind: kind)
        end
      end

      def dsc_name(fields)
        fields.skip(/\(/) ? dsc_text(fields) : fields.scan(/\S+/)
      end

      # DSC text can contain nested parentheses and escaped delimiters.
      def dsc_text(fields)
        start = fields.pos
        depth = 1
        while fields.skip_until(/\\.|[()]/)
          case fields.matched
          when "(" then depth += 1
          when ")" then depth -= 1
          end
          break if depth.zero?
        end
        return unless depth.zero?

        raw = fields.string.byteslice(start...(fields.pos - 1))
        Source::Lexer.decode_string(raw)
      end

      # A PostScript array has identity. Aliases (including dictionary entries)
      # share this reference until the immutable inventory is published.
      EncodingArray = Struct.new(:value) do
        def override(overrides)
          return if overrides.empty?

          self.value = if overrides.key?(nil) || overrides.value?(nil)
                         nil
                       else
                         value&.with_overrides(overrides)
                       end
        end
      end
      private_constant :EncodingArray

      # Executable array names and copy are not operands on the parser's
      # stack. Read the literal expression immediately before def instead.
      class EncodingDefinitions
        EMPTY = FontEncoding.new([])
        WRITES = [Model::Operators::Container::Put,
                  Model::Operators::Container::Putinterval].freeze
        PROCEDURE_OPERATORS = [
          Model::Operators::ControlFlow::For,
          Model::Operators::ControlFlow::Loop,
          Model::Operators::ControlFlow::Stopped,
          Model::Operators::Container::Forall,
        ].freeze
        BUILT_INS = {
          "StandardEncoding" => FontEncoding::STANDARD,
          "ISOLatin1Encoding" => FontEncoding::ISO_LATIN1,
        }.freeze

        def initialize(nodes, scopes, fonts)
          @nodes = nodes
          @scopes = scopes
          @fonts = fonts
        end

        def visit(node, index, invalidate: false)
          case node
          when *WRITES then put(index, invalidate: invalidate)
          when Model::Operators::Dictionary::Store
            store(node, index) unless invalidate
          else
            scan_calls(node, index)
          end
        end

        def dictionary_encoding(entries)
          # The parser pairs a dup/put's glyph name with the put operator,
          # leaving only the source vector under Encoding. The expression
          # cannot be reconstructed from those dictionary entries.
          return if entries.values.any? { |node| WRITES.include?(node.class) }

          resolve(entries["Encoding"])
        end

        def resolve(node)
          case node
          when Model::Literals::ArrayLiteral
            return if node.elements.size > 256

            names = node.elements.map { |element| glyph(element) }
            EncodingArray.new(FontEncoding.new(names)) if names.all?
          when Model::UnknownOperator
            named(node.keyword)
          end
        end

        def bind(index, store: false)
          index -= 1
          index -= 1 if keyword(index) == "readonly"
          index, overrides = read_overrides(index)
          start, encoding = base(index)
          return unless start&.positive?

          key = glyph(@nodes[start - 1])
          return unless key

          encoding&.override(overrides)
          binding_scope(key, store).bindings[key] = encoding
          true
        end

        # An already bound vector can also be modified by "Encoding n /g put".
        def put(index, invalidate: false)
          return if index < 3

          target, encoding = put_target(index)
          return unless encoding

          if keyword(target) == "dup"
            @retained_array = encoding
            @retained_at = index + 1
          end

          if !invalidate && target == index - 3
            encoding.override(assignments(index))
          else
            encoding.value = nil
          end
        end

        private

        def store(node, index)
          return if bind(index, store: true)

          # A computed replacement shadows this binding. Other references
          # still point at the original array.
          key = glyph(node.key)
          bindings = scope_for(key)&.bindings
          bindings[key] = nil if bindings&.[](key).is_a?(EncodingArray)
        end

        def binding_scope(key, store)
          scope = scope_for(key) if store
          scope || @scopes.last
        end

        def scan_calls(node, index)
          case node
          when Model::InvokeProcedure then invalidate_writes(node.procedure)
          when Model::Operators::ControlFlow::Exec
            invalidate_writes(node.operand)
          when Model::Operators::ControlFlow::Repeat
            invalidate_writes(node.body) unless zero_repetitions?(index)
          when *PROCEDURE_OPERATORS
            invalidate_writes(node.body)
          else
            scan_branches(node, index)
          end
        end

        # The parser also reports zero for a computed count. Only skip
        # the body when the source actually contains a literal zero.
        def zero_repetitions?(index)
          index >= 2 && number(@nodes[index - 2])&.zero?
        end

        def scan_branches(node, index)
          case node
          when Model::Operators::ControlFlow::If
            invalidate_writes(node.body) unless keyword(index - 2) == "false"
          when Model::Operators::ControlFlow::Ifelse
            condition = keyword(index - 3)
            invalidate_writes(node.if_body) unless condition == "false"
            invalidate_writes(node.else_body) unless condition == "true"
          end
        end

        # Procedures are inspected in isolation. Only a visible invocation
        # can affect the caller's arrays. Do not execute the procedure or
        # assume a particular control flow or result for its writes.
        def invalidate_writes(procedure)
          return unless procedure.is_a?(Model::Literals::Procedure)

          scanner = self.class.new(procedure.body, @scopes, @fonts)
          procedure.body.each_with_index do |node, index|
            scanner.visit(node, index, invalidate: true)
          end
        end

        # Skip the expressions for the key and value using the modeled stack
        # effects. An unmodeled operator (e.g. cvn) may take more operands,
        # so keep looking for a bound array up to the preceding statement.
        def put_target(index)
          each_target_position(index) do |position, uncertain|
            encoding = put_array(position)
            return [position, encoding] if encoding
            return unless uncertain
          end
          nil
        end

        def each_target_position(index)
          needed = 2
          uncertain = false
          (index - 1).downto(0) do |position|
            node = @nodes[position]
            case node
            when Model::Operators::Stack::Roll, Model::Operators::Stack::Exch
              needed = depth_before_rotation(node, needed)
            else
              yield position, uncertain if needed <= 0
              effect = operand_effect(node, needed)
              return if effect == :boundary

              uncertain |= effect.nil?
              needed -= effect || 1
            end
          end
        end

        # Trace the target's depth from the top back through a stack rotation.
        # roll also consumes its two numeric operands, which we walk past next.
        def depth_before_rotation(node, depth)
          if node.is_a?(Model::Operators::Stack::Exch)
            return (0..1).cover?(depth) ? 1 - depth : depth
          end

          if depth >= 0 && depth < node.count
            depth = (depth + node.positions) % node.count
          end
          depth + 2
        end

        # A dup duplicates the array reference, leaving it on the stack for
        # another adjacent dup/put. A fresh array or copy has no bound name.
        def put_array(position)
          if keyword(position) == "dup"
            return @retained_array if position == @retained_at

            position -= 1
          end
          return font_array(position) if keyword(position) == "get"
          if position.positive? && keyword(position) == "load"
            return named(glyph(@nodes[position - 1]))
          end

          named(keyword(position))
        end

        def font_array(position)
          return if position < 3
          return unless glyph(@nodes[position - 1]) == "Encoding"
          return unless keyword(position - 2) == "findfont"

          @fonts[glyph(@nodes[position - 3])]&.encoding
        end

        def operand_effect(node, needed)
          return 1 unless node.is_a?(Model::Operator)
          # Do not scan through an unresolved dup into a copy's source.
          return :boundary if needed <= 0 && node.keyword == "dup"
          return if node.class.consumes.nil?
          return :boundary if node.class.produces.zero?

          node.class.produces - node.class.consumes
        end

        def scope_for(name)
          @scopes.reverse_each.find { |scope| scope.bindings.key?(name) }
        end

        def named(name)
          scope = scope_for(name)
          unless scope
            return EncodingArray.new(BUILT_INS[name]) if BUILT_INS.key?(name)

            return
          end

          value = scope.bindings[name]
          value if value.is_a?(EncodingArray)
        end

        # Walk back over "dup code /glyph put" groups. The last write wins.
        def read_overrides(index)
          overrides = {}
          while index >= 3 && WRITES.include?(@nodes[index].class) &&
              keyword(index - 3) == "dup"
            overrides.merge!(assignments(index)) do |_code, last, _earlier|
              last
            end
            index -= 4
          end
          [index, overrides]
        end

        def assignments(index)
          code = byte(@nodes[index - 2])
          value = @nodes[index - 1]
          return { code => glyph(value) } if keyword(index) == "put"

          interval(code, value)
        end

        def interval(code, value)
          return { code => nil } unless value.is_a?(Model::Literals::ArrayLiteral)
          return { nil => nil } unless code
          return { code => nil } if code + value.elements.size > 256

          value.elements.each_with_index.to_h do |element, offset|
            [code + offset, glyph(element)]
          end
        end

        def base(index)
          return [index - 6, EncodingArray.new(EMPTY)] if notdef_loop?(index)
          return [index - 1, EncodingArray.new(EMPTY)] if array?(index)

          resolve_base(index, copy_source(index))
        end

        def resolve_base(index, source)
          node = @nodes[source] if source.positive?
          return unless node.is_a?(Model::UnknownOperator) ||
            node.is_a?(Model::Literals::ArrayLiteral)

          encoding = resolve(node)
          [source, source == index ? encoding : encoding&.dup]
        end

        def array?(index)
          index.positive? && keyword(index) == "array" &&
            number(@nodes[index - 1]) == 256
        end

        def copy_source(index)
          return index unless keyword(index) == "copy"
          return index - 3 if array?(index - 1)
          return index - 4 if keyword(index - 1) == "array" &&
            keyword(index - 2) == "length" && keyword(index - 3) == "dup"

          index
        end

        # Recognize the conventional Type 1 initializer without running it.
        def notdef_loop?(index)
          return false unless keyword(index) == "for" && array?(index - 5)

          bounds = @nodes[index - 4, 3].map { |node| number(node) }
          return false unless bounds == [0, 1, 255]

          procedure = @nodes[index - 1]
          return false unless procedure.is_a?(Model::Literals::Procedure)

          notdef_body?(procedure.body)
        end

        def notdef_body?(body)
          body.size == 5 && number(body[0]) == 1 &&
            body[1].is_a?(Model::Operators::Stack::Index) &&
            body[2].is_a?(Model::Operators::Stack::Exch) &&
            glyph(body[3]) == ".notdef" &&
            body[4].is_a?(Model::Operators::Container::Put)
        end

        def byte(node)
          value = number(node)
          value if value&.between?(0, 255)
        end

        def glyph(node)
          node.value if node.is_a?(Model::Literals::Name) && node.literal?
        end

        def number(node)
          node.value if node.is_a?(Model::Literals::Number) &&
            node.value.is_a?(Integer)
        end

        def keyword(index)
          node = @nodes[index] if index >= 0
          node.keyword if node.respond_to?(:keyword)
        end
      end
      private_constant :EncodingDefinitions

      # Track only statically bound dictionaries within this sequence. A
      # procedure or array gets its own scopes so its defs cannot leak out.
      class Dictionaries
        Scope = Struct.new(:bindings, :start, :copied)
        attr_reader :scopes, :closed

        def initialize(nodes, bindings, fonts)
          @nodes = nodes
          @scopes = [Scope.new(bindings)]
          @encodings = EncodingDefinitions.new(nodes, scopes, fonts)
        end

        def visit(node, index)
          case node
          when Model::Operators::Dictionary::Begin
            open_scope(index)
          when Model::Operators::Dictionary::End
            @closed = nil
            return if scopes.one?

            @closed = scopes.pop
            yield closed.bindings
          when Model::Operators::Dictionary::Def
            bind(node, index)
          else
            @encodings.visit(node, index)
          end
        end

        def entries_for(dictionary)
          entries = dictionary.entries.dup
          if entries.key?("Encoding")
            entries["Encoding"] = @encodings.dictionary_encoding(entries)
          end
          entries
        end

        def lookup(node)
          return unless node.is_a?(Model::UnknownOperator)

          scope = scopes.reverse_each.find { |s| s.bindings.key?(node.keyword) }
          value = scope&.bindings&.fetch(node.keyword)
          value if value.is_a?(Hash)
        end

        # The name precedes either a fresh dictionary or the source findfont.
        # A fresh dictionary can survive begin via dup or currentdict.
        def retained_name
          return unless closed

          dict = dictionary_index(closed.start)
          return unless dict

          start = closed.copied ? source_font_index(dict - 1) : dict
          @nodes[start - 2] if start >= 2
        end

        private

        def dictionary_index(index)
          index -= 1
          index -= 1 if %w[dup copy].include?(keyword_at(index))
          index if keyword_at(index) == "dict"
        end

        def open_scope(index)
          entries = lookup(@nodes[index - 1]) if index.positive?
          scopes << Scope.new(entries || {}, index, copied_font?(index))
        end

        def bind(node, index)
          return if @encodings.bind(index)
          return unless node.key.is_a?(Model::Literals::Name)

          scopes.last.bindings[node.key.value] = binding_value(node.value)
        end

        def binding_value(value)
          case value
          when Model::Literals::Dictionary then entries_for(value)
          when Model::Computed then {} if value.operator_keyword == "dict"
          else value
          end
        end

        def copied_font?(index)
          # Either copy the dictionary before begin or populate it with forall.
          copy = keyword_at(index - 1) == "copy"
          forall = @nodes[index + 1].is_a?(Model::Literals::Procedure) &&
            keyword_at(index + 2) == "forall"
          return false unless copy || forall

          dict = index - (copy ? 2 : 1)
          keyword_at(dict) == "dict" && source_font_index(dict - 1)
        end

        def source_font_index(index)
          # The destination may reserve extra slots with length N add.
          if keyword_at(index) == "add" &&
              @nodes[index - 1].is_a?(Model::Literals::Number)
            index -= 2
          end
          return unless keyword_at(index) == "length" &&
            keyword_at(index - 1) == "dup" &&
            keyword_at(index - 2) == "findfont"

          index - 2
        end

        def keyword_at(index)
          node = @nodes[index] if index >= 0
          node.keyword if node.respond_to?(:keyword)
        end
      end
      private_constant :Dictionaries

      def scan_sequence(nodes, resource = nil, internal: false, bindings: {},
                        fonts: {})
        dictionaries = Dictionaries.new(nodes, bindings, fonts)
        components = font_components(nodes)
        nodes.each_with_index do |node, index|
          dictionaries.visit(node, index) do |entries|
            name = resource if dictionaries.scopes.one?
            scan_font_dictionary(entries, resource: name) unless internal
          end
          scan_node(node, dictionaries, resource,
                    internal: internal || components.key?(node))
          scan_operator(nodes, index, dictionaries, resource)
        end
        scan_open_scopes(dictionaries, resource) unless internal
      end

      def scan_open_scopes(dictionaries, resource)
        dictionaries.scopes.each do |scope|
          scan_font_dictionary(scope.bindings, resource: resource)
        end
      end

      # Def operands also appear earlier in the sequence. Identify FDArray
      # values before walking them: their dictionaries are CIDFont components,
      # not independently embedded fonts. Explicit uses still get inspected.
      def font_components(nodes)
        components = {}.compare_by_identity
        nodes.grep(Model::Operators::Dictionary::Def).each do |node|
          components[node.value] = true if literal_name(node.key) == "FDArray"
        end
        components
      end

      def scan_node(node, dictionaries, resource = nil, internal: false)
        case node
        when Model::Operators::Font::Findfont
          record(literal_name(node.name))
        when Model::Literals::Procedure
          scan_sequence(node.body, internal: internal)
        when Model::Literals::ArrayLiteral
          scan_sequence(node.elements, internal: internal)
        when Model::Literals::Dictionary
          unless internal
            scan_font_dictionary(dictionaries.entries_for(node),
                                 resource: resource)
          end
          scan_dictionary_values(node.entries, dictionaries, internal)
        end
      end

      def scan_dictionary_values(entries, dictionaries, internal)
        entries.each do |key, value|
          scan_node(value, dictionaries, internal: internal || key == "FDArray")
        end
      end

      def scan_operator(nodes, index, dictionaries, resource = nil)
        node = nodes[index]
        return unless node.is_a?(Model::UnknownOperator)

        if node.keyword == "usecmap"
          record_usecmap(nodes[index - 1], resource) if index >= 1
        elsif index >= 2
          scan_font_operator(node.keyword, nodes, index, dictionaries)
        end
      end

      def scan_font_operator(keyword, nodes, index, dictionaries)
        case keyword
        when "selectfont"
          if font_scale?(nodes[index - 1])
            record(literal_name(nodes[index - 2]))
          end
        when "definefont"
          register_font(nodes, index, dictionaries)
        else
          scan_resource_operator(keyword, nodes, index)
        end
      end

      def scan_resource_operator(keyword, nodes, index)
        case keyword
        when "findresource"
          record_resource(nodes[index - 2], nodes[index - 1])
        when "composefont"
          record_composite(nodes, index) if index >= 3
        when "StartData"
          record_cff(nodes[index - 2]) if nodes[index - 1].is_a?(Model::Literals::Number)
        end
      end

      # /Parent usecmap, inside a CMap resource: the parent is referenced and
      # the enclosing CMap names it as its usecmap parent.
      def record_usecmap(node, resource)
        parent = literal_name(node)
        return unless parent

        record(parent, kind: :cmap)
        record(resource, usecmap: parent) if resource
      end

      def record_resource(name, category)
        kind = CATEGORIES[literal_name(category)]
        record(literal_name(name), kind: kind) if kind
      end

      # name CMapName [descendants] composefont
      def record_composite(nodes, index)
        name = literal_name(nodes[index - 3])
        return unless name

        cmap = literal_name(nodes[index - 2])
        record(cmap, kind: :cmap)
        descendants = descendant_names(nodes[index - 1])
        descendants.each { |child| record(child, kind: :cidfont) }
        record(name, embedded: true, font_type: 0, cmap: cmap,
                     descendants: descendants)
      end

      def descendant_names(node)
        return [] unless node.is_a?(Model::Literals::ArrayLiteral)

        node.elements.filter_map { |element| literal_name(element) }
      end

      # FontSetInit: /Name length StartData, followed by CFF data.
      def record_cff(name)
        record(literal_name(name), embedded: true, font_type: 2)
      end

      def register_font(nodes, index, dictionaries)
        key = nodes[index - 2]
        operand = nodes[index - 1]
        case operand
        when Model::Operators::Dictionary::End
          key = dictionaries.retained_name
        when Model::Operators::Stack::Exch
          return if index < 3

          operand = nodes[index - 3]
        end
        name = literal_name(key)
        defined_font(name, operand, dictionaries) if name
      end

      def defined_font(name, operand, dictionaries)
        case operand
        when Model::Literals::Dictionary
          entries = dictionaries.entries_for(operand)
        when Model::Operators::Dictionary::End
          scope = dictionaries.closed
          if scope&.copied
            return record(name, encoding: font_encoding(scope.bindings))
          end

          entries = scope&.bindings
        else
          entries = dictionaries.lookup(operand)
        end
        scan_font_dictionary(entries, name: name) if entries
      end

      def font_scale?(node)
        node.is_a?(Model::Literals::Number) ||
          node.is_a?(Model::Literals::ArrayLiteral)
      end

      def scan_font_dictionary(entries, name: nil, resource: nil)
        font_type = number(entries["FontType"])
        cid_font_type = number(entries["CIDFontType"])
        if name.nil? && font_type.nil? && cid_font_type.nil?
          return record_resource_encoding(resource, entries)
        end

        name ||= dictionary_name(entries) || resource
        record(name, embedded: true, font_type: font_type,
                     cid_font_type: cid_font_type,
                     encoding: font_encoding(entries))
      end

      def record_resource_encoding(resource, entries)
        return unless @fonts[resource]&.kind == :font

        encoding = font_encoding(entries)
        record(resource, encoding: encoding) if encoding
      end

      def font_encoding(entries)
        return if number(entries["FontType"])&.zero? || entries["CIDFontType"]

        encoding = entries["Encoding"]
        encoding if encoding.is_a?(EncodingArray)
      end

      def dictionary_name(entries)
        literal_name(entries["CIDFontName"]) ||
          literal_name(entries["FontName"])
      end

      def literal_name(node)
        case node
        when Model::Literals::Name then node.value if node.literal?
        when Model::Literals::StringLiteral then node.value
        end
      end

      def number(node)
        node.value if node.is_a?(Model::Literals::Number)
      end
    end
  end
end
