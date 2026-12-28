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

      def initialize(program)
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
        attr_reader :scopes, :closed, :definitions

        def initialize(nodes, parent: nil)
          @nodes = nodes
          @scopes = [{}]
          @definitions = FontDefinitions.new(nodes, parent: parent&.definitions)
        end

        def visit(node, index)
          case node
          when Model::Operators::Dictionary::Begin
            open_scope(index)
          when Model::Operators::Dictionary::End
            @closed = nil
            return if scopes.one?

            @closed = scopes.pop
            yield closed
          when Model::Operators::Dictionary::Def
            bind(node)
          end
        end

        def reference_at(index)
          @definitions.reference_at(index)
        end

        def definition_at(index, node)
          @definitions.at(index, node)
        end

        def lookup(node)
          return unless node.is_a?(Model::UnknownOperator)

          scope = scopes.reverse_each.find { |s| s.key?(node.keyword) }
          value = scope&.fetch(node.keyword)
          value if value.is_a?(Hash)
        end

        private

        def open_scope(index)
          entries = lookup(@nodes[index - 1]) if index.positive?
          scopes << (entries || {})
        end

        def bind(node)
          return unless node.key.is_a?(Model::Literals::Name)

          scopes.last[node.key.value] = binding_value(node.value)
        end

        def binding_value(value)
          case value
          when Model::Literals::Dictionary then value.entries.dup
          when Model::Computed then {} if value.operator_keyword == "dict"
          else value
          end
        end
      end
      private_constant :Dictionaries

      def scan_sequence(nodes, resource = nil, internal: false, parent: nil)
        dictionaries = Dictionaries.new(nodes, parent: parent)
        components = font_components(nodes)
        nodes.each_with_index do |stored, index|
          dictionaries.visit(stored, index) do |entries|
            name = resource if dictionaries.scopes.one?
            scan_font_dictionary(entries, resource: name) unless internal
          end
          node = dictionaries.reference_at(index)
          scan_node(node, dictionaries, resource,
                    internal: internal || components.key?(stored))
          scan_operator(node, nodes, index, dictionaries, resource)
        end
        scan_open_scopes(dictionaries, resource) unless internal
      end

      def scan_open_scopes(dictionaries, resource)
        dictionaries.scopes.each do |scope|
          scan_font_dictionary(scope, resource: resource)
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
        when Model::Operators::Font::Selectfont
          record(literal_name(node.name)) if font_scale?(node.size)
        when Model::Operators::Resource::Findresource
          record_resource(node.key, node.category)
        else
          scan_composite_node(node, dictionaries, resource, internal)
        end
      end

      def scan_composite_node(node, dictionaries, resource, internal)
        case node
        when Model::Literals::Procedure
          scan_sequence(node.body, internal: internal, parent: dictionaries)
        when Model::Literals::ArrayLiteral
          scan_sequence(node.elements, internal: internal, parent: dictionaries)
        when Model::Literals::Dictionary
          scan_font_dictionary(node.entries, resource: resource) unless internal
          scan_dictionary_values(node.entries, dictionaries, internal)
        end
      end

      def scan_dictionary_values(entries, dictionaries, internal)
        entries.each do |key, value|
          scan_node(value, dictionaries, internal: internal || key == "FDArray")
        end
      end

      def scan_operator(node, nodes, index, dictionaries, resource)
        case node
        when Model::UnknownOperator
          scan_unknown_operator(node.keyword, nodes, index, resource)
        when Model::Operators::Font::Definefont
          register_font(node, index, dictionaries) if index >= 2
        when Model::Operators::Font::Composefont
          record_composite(node) if index >= 3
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
      def record_composite(node)
        name = literal_name(node.name)
        return unless name

        cmap = literal_name(node.cmap)
        record(cmap, kind: :cmap)
        descendants = node.cid_font_operands.filter_map do |operand|
          literal_name(operand)
        end
        descendants.each { |child| record(child, kind: :cidfont) }
        record(name, embedded: true, font_type: 0, cmap: cmap,
                     descendants: descendants)
      end

      # FontSetInit: /Name length StartData, followed by CFF data.
      def record_cff(name)
        record(literal_name(name), embedded: true, font_type: 2)
      end

      def register_font(node, index, dictionaries)
        definition = dictionaries.definition_at(index, node)
        name = literal_name(definition.name)
        return unless name
        return record(name) if definition.copied?

        entries = font_entries(definition.operand, dictionaries)
        scan_font_dictionary(entries, name: name) if entries
      end

      def font_entries(operand, dictionaries)
        case operand
        when Model::Literals::Dictionary then operand.entries
        when Model::Operators::Dictionary::End then dictionaries.closed
        else dictionaries.lookup(operand)
        end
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
                     cid_font_type: cid_font_type)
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
