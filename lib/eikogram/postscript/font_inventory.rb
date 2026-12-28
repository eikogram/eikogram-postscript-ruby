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
    # encoding is a FontEncoding for recognised top-level declarations,
    # otherwise nil. The compact to_h summary omits the vector.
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
                         :encoding, keyword_init: true) do
        def to_h(&block)
          super(&nil).except(:encoding).to_h(&block)
        end
      end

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
        @encodings = Encodings.new(program.body)
      end

      def call
        scan_program
        @encodings.ambiguous.each { |name| @fonts[name]&.encoding = nil }
        @fonts.values.sort_by(&:name).each(&:freeze).freeze
      end

      private

      def record(name, embedded: false, kind: nil, **attributes)
        return if name.to_s.empty?

        entry = @fonts[name] ||= new_entry(name)
        entry.classification = :embedded if embedded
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
        start = 0
        each_resource_boundary do |position, text|
          scan_sequence(@program.body[start...position], resources.last)
          start = position
          update_resources(resources, text)
        end
        scan_sequence(@program.body[start..], resources.last)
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

      # Match syntax in the top-level body only. Executable vector names
      # survive here even when the parser cannot resolve a def's operands.
      class Encodings
        IMMEDIATE = Model::Literals::Name.new("", literal: true)
        VECTOR_ACCESS = Ractor.make_shareable([[:Encoding, "get"],
                                               %w[begin Encoding]])
        COPY_KEYS = Ractor.make_shareable(
          [1, "index", :FID, "ne", ["def"], %w[pop pop], "ifelse"],
        )
        BUILTINS = { "StandardEncoding" => FontEncoding::STANDARD,
                     "ISOLatin1Encoding" => FontEncoding::ISO_LATIN1 }.freeze
        attr_reader :ambiguous

        def initialize(body)
          @body = body
          @values = {}.compare_by_identity
          @registered = {}
          @ambiguous = []
          @tokens = body.map { |node| token(node) }
          @written = written_dictionaries
          body.each_with_index do |node, index|
            case node
            when Model::Literals::Dictionary then inline(node, index)
            when Model::Operators::Font::Findfont then check_alias(index)
            when Dictionaries::ENCODING then declaration(index)
            end
          end
        end

        def [](node) = @values[node]

        def register(name)
          ambiguous << name if @registered[name]
          @registered[name] = true
        end

        private

        def inline(node, index)
          return if @tokens[index + 1] == "def" && written_alias?(index - 1)

          value = node["Encoding"]
          @values[value] = direct(token(value)) if value && node.paired?
        end

        # Procedures can invalidate a vector, but cannot establish a binding.
        def bindings(body, names = {})
          keys = binding_keys(body)
          body.each_with_index do |node, index|
            case node
            when Model::Literals::Procedure then bindings(node.body, names)
            when Model::Literals::ArrayLiteral
              bindings(node.elements, names)
            when Model::UnknownOperator
              invalidate_use(names, node.keyword, body, index)
            when Model::Literals::Name
              bind_vector(names, body, index, keys)
            end
          end
          names
        end

        # A dictionary put can replace the binding. A load exposes the
        # vector to writes through aliases. Only def completes a vector.
        def binding_keys(body)
          keys = {}.compare_by_identity
          body.each do |node|
            case node
            when Model::Operators::Dictionary::Def,
                 Model::Operators::Dictionary::Store,
                 Model::Operators::Dictionary::Load,
                 Model::Operators::Container::Put
              keys[node.key] = true
            end
          end
          keys
        end

        def invalidate_use(names, key, body, index)
          return if index.positive? && body[index - 1] == Dictionaries::ENCODING

          names[key] = nil
        end

        def bind_vector(names, body, index, keys)
          node = body[index]
          return unless keys[node] || unresolved_key?(body, index, keys)

          unique = body.equal?(@body) && !names.key?(node.value)
          names[node.value] = unique ? index : nil
        end

        # The lexer represents //Vec as an empty literal name followed by /Vec.
        def unresolved_key?(body, index, keys)
          return true if index.positive? && body[index - 1] == IMMEDIATE

          value = body[index + 1]
          case value
          when Model::UnknownOperator, Model::Operators::Stack::Exch
            body[index + 2].is_a?(Model::Operators::Dictionary::Def) ||
              body[index + 2].is_a?(Model::Operators::Dictionary::Store)
          when Model::Literals::ArrayLiteral
            keys.key?(value)
          else
            false
          end
        end

        # Keep literal names (symbols) distinct from operators (strings).
        def token(node)
          case node
          when Model::Literals::Name then node.value.to_sym if node.literal?
          when Model::Literals::Number then node.value if node.integer?
          else operator_token(node)
          end
        end

        def operator_token(node)
          case node
          when Model::Literals::Procedure then node.body.map { |n| token(n) }
          when Model::InvokeProcedure then nil
          when Model::Operator then node.keyword
          else node
          end
        end

        def declaration(index)
          if @tokens[index + 2] == "def"
            @values[@body[index + 2]] = direct(@tokens[index + 1])
          end

          reencode(index + 1) if classic_copy?(index)
        end

        # Inspect the two ways of accessing the vector without evaluating
        # the PostScript. A vector saved under another name can also mutate.
        def written_dictionaries
          written = {}
          @tokens.each_cons(2).with_index do |pair, index|
            next unless VECTOR_ACCESS.include?(pair)
            next unless vector_write?(index + 2)

            receiver = index - 1
            receiver -= 1 if @tokens[receiver] == "dup"
            mark_written(written, receiver) if receiver >= 0
          end
          written
        end

        def vector_write?(index)
          index += 1 if @tokens[index] == "dup"
          %w[put putinterval].include?(@tokens[index + 2]) ||
            @tokens[index + 1, 2] == %w[exch def]
        end

        def mark_written(written, index)
          receiver = @tokens[index]
          if receiver == "findfont" && index.positive?
            ambiguous << @tokens[index - 1].to_s
          else
            written[receiver] = true
          end
        end

        def written_alias?(index)
          index >= 0 && @tokens[index].is_a?(Symbol) &&
            @written[@tokens[index].to_s]
        end

        def check_alias(index)
          key = if @tokens[index + 1] == "def"
                  index - 2
                elsif @tokens[index + 2, 2] == %w[exch def]
                  index + 1
                end

          ambiguous << @tokens[index - 1].to_s if key && written_alias?(key)
        end

        def classic_copy?(index)
          index >= 8 && (@tokens[index - 8, 8] in
            [Symbol, "findfont", "dup", "length", "dict", "begin",
             COPY_KEYS, "forall"])
        end

        def direct(value)
          return BUILTINS[value] unless value.is_a?(Model::Literals::ArrayLiteral)
          return if value.elements.size > 256

          names = value.elements.map { |element| token(element) }
          FontEncoding.new(names.map(&:to_s)) if names.all?(Symbol)
        end

        def reencode(index)
          @bindings ||= bindings(@body)
          base = direct(@tokens[index]) || bound_vector(index)
          encoding, last = vector(index, base)
          return unless encoding
          return unless @tokens[last + 1, 6] in
            ["currentdict", "end", Symbol, "exch", "definefont", "pop"]

          @values[@body[last + 2]] = encoding
        end

        def bound_vector(index)
          name = @tokens[index]
          return unless name.is_a?(String)

          start = @bindings[name]
          return unless start && start < index

          encoding, last = vector(start + 1, direct(@tokens[start + 1]))
          encoding if last && last < index
        end

        def vector(index, encoding)
          return unless encoding
          return [encoding, index + 1] if @tokens[index + 1] == "def"

          if @tokens[index + 1, 3] == [256, "array", "copy"]
            overrides(encoding, index + 4)
          elsif @tokens[index].is_a?(Model::Literals::ArrayLiteral)
            overrides(encoding, index + 1)
          end
        end

        def overrides(encoding, index)
          changes = {}
          while @tokens[index, 4] in
              ["dup", Integer => code, Symbol => glyph, "put"]
            return unless code.between?(0, 255)

            changes[code] = glyph.to_s
            index += 4
          end
          [encoding.with_overrides(changes), index] if @tokens[index] == "def"
        end
      end
      private_constant :Encodings

      # Track only statically bound dictionaries within this sequence. A
      # procedure or array gets its own scopes so its defs cannot leak out.
      class Dictionaries
        Scope = Struct.new(:bindings, :start, :copied)
        ENCODING = Model::Literals::Name.new("Encoding", literal: true)
        attr_reader :scopes, :closed

        def initialize(nodes)
          @nodes = nodes
          @scopes = [Scope.new({})]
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
          when Model::Operators::Container::Put,
               Model::Operators::Container::Putinterval
            invalidate_encoding(index)
          end
        end

        def lookup(node)
          return unless node.is_a?(Model::UnknownOperator)

          scope = defining_scope(node.keyword)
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

        def defining_scope(key)
          scopes.reverse_each.find { |scope| scope.bindings.key?(key) }
        end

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
          entries = scopes.last.bindings
          if index >= 2 && @nodes[index - 2] == ENCODING
            entries["Encoding"] = entries.key?("Encoding") ? nil : node
          elsif (key = node.key).is_a?(Model::Literals::Name)
            entries[key.value] = binding_value(node.value)
          end
        end

        def invalidate_encoding(index)
          target = index - 3
          target -= 1 if keyword_at(target) == "dup"
          scope = encoding_write_scope(target)
          scope.bindings["Encoding"] = nil if scope
        end

        def encoding_write_scope(target)
          return defining_scope("Encoding") if keyword_at(target) == "Encoding"

          target -= 2 if keyword_at(target) == "get"
          return unless keyword_at(target) == "currentdict"

          scopes.last if @nodes[target + 1] == ENCODING
        end

        def binding_value(value)
          case value
          when Model::Literals::Dictionary then value.entries.dup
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

      def scan_sequence(nodes, resource = nil, internal: false)
        dictionaries = Dictionaries.new(nodes)
        components = font_components(nodes)
        nodes.each_with_index do |node, index|
          dictionaries.visit(node, index) do |entries|
            name = resource if dictionaries.scopes.one?
            scan_font_dictionary(entries, resource: name) unless internal
          end
          scan_node(node, resource,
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

      def scan_node(node, resource = nil, internal: false)
        case node
        when Model::Operators::Font::Findfont
          record(literal_name(node.name))
        when Model::Literals::Procedure
          scan_sequence(node.body, internal: internal)
        when Model::Literals::ArrayLiteral
          scan_sequence(node.elements, internal: internal)
        when Model::Literals::Dictionary
          scan_font_dictionary(node.entries, resource: resource) unless internal
          scan_dictionary_values(node.entries, internal)
        end
      end

      def scan_dictionary_values(entries, internal)
        entries.each do |key, value|
          scan_node(value, internal: internal || key == "FDArray")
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
        return unless name

        defined_font(name, operand, dictionaries)
        @encodings.register(name)
      end

      def defined_font(name, operand, dictionaries)
        case operand
        when Model::Literals::Dictionary
          entries = operand.entries
        when Model::Operators::Dictionary::End
          scope = dictionaries.closed
          return record(name, encoding: @encodings[operand]) if scope&.copied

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
        return if name.nil? && font_type.nil? && cid_font_type.nil?

        name ||= dictionary_name(entries) || resource
        record(name, embedded: true, font_type: font_type,
                     cid_font_type: cid_font_type,
                     encoding: @encodings[entries["Encoding"]])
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
