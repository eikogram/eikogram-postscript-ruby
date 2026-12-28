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
    #
    # Resource boundaries supply names for otherwise anonymous dictionaries.
    #
    # kind is :font, :cidfont or :cmap. CMap resources are recorded from
    # %%BeginResource: CMap, needed CMap lines and /X /CMap findresource.
    # composefont records a Type 0 font (font_type 0) with its cmap name and
    # descendant CIDFont names. A FontSetInit "/Name length StartData" is an
    # embedded CFF font (font_type 2).
    class FontInventory
      include LiteralFontOperands

      STANDARD_14 = %w[
        Courier Courier-Bold Courier-Oblique Courier-BoldOblique
        Helvetica Helvetica-Bold Helvetica-Oblique Helvetica-BoldOblique
        Times-Roman Times-Bold Times-Italic Times-BoldItalic Symbol ZapfDingbats
      ].freeze

      Entry = Struct.new(:name, :kind, :classification, :font_type,
                         :cid_font_type, :cmap, :usecmap, :descendants,
                         keyword_init: true)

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

      def initialize(program, &on_registration)
        @on_registration = on_registration
        @program = program
        @fonts = {}
      end

      def call
        scan_program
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

      # Track only statically bound dictionaries within this sequence. A
      # procedure or array gets its own scopes so its defs cannot leak out.
      class Dictionaries
        Scope = Struct.new(:bindings, :start, :copied)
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
            bind(node)
          end
        end

        def lookup(node)
          return unless node.is_a?(Model::UnknownOperator)

          scope = scopes.reverse_each.find { |s| s.bindings.key?(node.keyword) }
          value = scope&.bindings&.fetch(node.keyword)
          value if value.is_a?(Hash)
        end

        # Match only the written currentdict registration forms. An executable
        # CIDFontName or CMapName must come from this same dictionary.
        def current_resource_key(index, category)
          operands = @nodes[[0, index - 5].max...(index - 1)]
          case operands
          in [*, Model::Operators::Dictionary::Currentdict,
              Model::Operators::Dictionary::End, key, Model::Operators::Stack::Exch]
            key
          in [*, key, Model::Operators::Dictionary::Currentdict,
              Model::Operators::Dictionary::End]
            resource_key(key, category, closed)
          in [*, key, Model::Operators::Dictionary::Currentdict]
            resource_key(key, category, scopes.last)
          else nil
          end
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

        def resource_key(key, category, scope)
          return key unless key.is_a?(Model::UnknownOperator)
          return unless key.keyword == "#{category}Name"

          scope&.bindings&.fetch(key.keyword, nil)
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

        def bind(node)
          return unless node.key.is_a?(Model::Literals::Name)

          scopes.last.bindings[node.key.value] = binding_value(node.value)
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
          scan_composite_node(node, resource, internal || components.key?(node))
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

      def scan_reference(node, nodes, index)
        case node
        when Model::Operators::Font::Findfont
          record(literal_name(node.name))
        when Model::Operators::Font::Selectfont
          record(selection_name(node, nodes, index))
        when Model::Operators::Resource::Findresource
          return unless adjacent_operands?(node, nodes, index)

          record_resource(node.key, node.category)
        end
      end

      # The parsed scale may precede discarded operands. A bare name
      # immediately before that scale can hide the actual font name.
      def selection_name(node, nodes, index)
        scale = node.scale
        return unless inventory_scale?(scale)

        index -= 1 while index.positive? && !nodes[index - 1].equal?(scale)
        return if index >= 2 && nodes[index - 2].is_a?(Model::UnknownOperator)

        literal_name(node.name)
      end

      # The inventory identifies the font without evaluating its matrix.
      def inventory_scale?(scale)
        scale.is_a?(Model::Literals::Number) ||
          scale.is_a?(Model::Literals::ArrayLiteral)
      end

      def scan_composite_node(node, resource, internal)
        case node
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
          scan_composite_node(value, nil, internal || key == "FDArray")
        end
      end

      def scan_operator(nodes, index, dictionaries, resource = nil)
        node = nodes[index]
        case node
        when Model::Operators::Font::Findfont, Model::Operators::Font::Selectfont,
             Model::Operators::Resource::Findresource
          scan_reference(node, nodes, index)
        when Model::Operators::Resource::Defineresource
          register_resource(nodes, index, dictionaries)
        when Model::Operators::Font::Composefont
          record_composite(node, nodes, index)
        when Model::Operators::Font::Definefont
          register_font(nodes, index, dictionaries)
        when Model::UnknownOperator
          scan_unknown_operator(node.keyword, nodes, index, resource)
        end
      end

      def scan_unknown_operator(keyword, nodes, index, resource)
        if keyword == "usecmap"
          record_usecmap(nodes[index - 1], resource) if index >= 1
        elsif keyword == "StartData" && index >= 2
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
      def record_composite(node, nodes, index)
        key, map = inventory_composite_names(nodes, index)
        name = literal_name(key)
        return unless name

        cmap = literal_name(map)
        descendants = inventory_descendants(node, nodes[index - 1])

        record(cmap, kind: :cmap)
        descendants.each { |child| record(child, kind: :cidfont) }
        record(name, embedded: true, font_type: 0, cmap: cmap,
                     descendants: descendants)
      end

      # A bare dictionary name occupies a source position even when the
      # parser cannot supply its value to the typed operator.
      def inventory_composite_names(nodes, index)
        return if index < 3

        case nodes[index - 1]
        when Model::Literals::ArrayLiteral, Model::UnknownOperator
          if nodes[index - 2].is_a?(Model::Operators::Resource::Findresource)
            cmap = lookup_key(nodes, index - 2, "CMap")
            [nodes[index - 5], cmap] if cmap && index >= 5
          else
            nodes[index - 3, 2]
          end
        end
      end

      def inventory_descendants(node, operand)
        return [] unless operand.is_a?(Model::Literals::ArrayLiteral)
        return [] unless node.cid_fonts.equal?(operand)

        excluded = non_descendant_operands(node.cid_fonts)
        node.direct_cid_fonts.filter_map do |child|
          literal_name(child) unless excluded.key?(child)
        end
      end

      # Of a resource lookup's two operands, only a CIDFont key is a child.
      def non_descendant_operands(array)
        excluded = {}.compare_by_identity
        array.grep(Model::Operators::Resource::Findresource).each do |op|
          excluded[op.category] = true
          excluded[op.key] = true unless literal_name(op.category) == "CIDFont"
        end
        excluded
      end

      # FontSetInit: /Name length StartData, followed by CFF data.
      def record_cff(name)
        record(literal_name(name), embedded: true, font_type: 2)
      end

      def register_resource(nodes, index, dictionaries)
        return unless @on_registration

        node = nodes[index]
        return unless adjacent?(nodes, index, node.category)

        category = literal_name(node.category)
        return unless CATEGORIES.key?(category)

        key = if direct_reference?(node, nodes, index)
                node.key
              else
                dictionaries.current_resource_key(index, category)
              end
        @on_registration.call(node, literal_name(key))
      end

      def register_font(nodes, index, dictionaries)
        return if index < 2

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
        defined_font(nodes[index], name, operand, dictionaries) if name
      end

      def defined_font(node, name, operand, dictionaries)
        entries, copied = definition_entries(operand, dictionaries)
        return unless entries

        @on_registration&.call(node, name)
        return record(name) if copied

        scan_font_dictionary(entries, name: name)
      end

      def definition_entries(operand, dictionaries)
        case operand
        when Model::Literals::Dictionary
          [operand.entries, false]
        when Model::Operators::Dictionary::End
          scope = dictionaries.closed
          [scope.bindings, scope.copied] if scope
        else
          [dictionaries.lookup(operand), false]
        end
      end

      def scan_font_dictionary(entries, name: nil, resource: nil)
        font_type = number(entries["FontType"])
        cid_font_type = number(entries["CIDFontType"])
        return if name.nil? && font_type.nil? && cid_font_type.nil?

        name ||= dictionary_name(entries) || resource
        record(name, embedded: true, font_type: font_type,
                     cid_font_type: cid_font_type)
      end

      def dictionary_name(entries)
        literal_name(entries["CIDFontName"]) ||
          literal_name(entries["FontName"])
      end

      def number(node)
        node.value if node.is_a?(Model::Literals::Number)
      end
    end
  end
end
