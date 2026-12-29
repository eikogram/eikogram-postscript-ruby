# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      # Top-level program node. Carries DSC header (BoundingBox, Title,
      # etc.) and the body — an ordered list of statements, each either a
      # literal (Number/Name/String/Array/Procedure/Dictionary) or an
      # Operator instance, with DSC markers and inline data in source order.
      class Program
        include LiteralFontOperands

        attr_reader :header, :body, :dsc_comments

        def initialize(header: Header.new, body: [], dsc_comments: [],
                       delimited_readers: {})
          @header = header
          @body = body
          @dsc_comments = dsc_comments.dup.freeze
          @delimited_readers = delimited_readers.dup.freeze
          freeze
        end

        # A whitespace separator after this operator would start inline data.
        def delimited_reader?(statement)
          @delimited_readers.key?(statement)
        end

        def with(header: nil, body: nil)
          Program.new(header: header || @header, body: body || @body,
                      dsc_comments: @dsc_comments,
                      delimited_readers: @delimited_readers)
        end

        def append(statement)
          with(body: @body + [statement])
        end

        def concat(statements)
          with(body: @body + statements)
        end

        # Bytes read by an image from currentfile, including any filter
        # terminator. They are neither executable code nor a stack operand.
        class InlineData
          attr_reader :bytes

          def initialize(bytes)
            @bytes = bytes.b.freeze
            freeze
          end
        end

        # Index of the next top-level statement, or body.size at EOF.
        # Comments inside a composite take that composite's index.
        class DscComment
          attr_reader :text, :body_index

          def initialize(text:, body_index:)
            @text = text.dup.freeze
            @body_index = body_index
            freeze
          end
        end

        FontResource = Struct.new(:name, :category, keyword_init: true)

        # Each statically named resource appears once per category, in order
        # of first use or definition. Procedure bodies are inspected as stored.
        # Only literally written operands are reported; computed operands are
        # not resolved (no stack emulation).
        # A name or string must precede its operator in the same sequence,
        # separated only by that operator's other literal operands. Descendants
        # must be a literal array consisting entirely of names or strings.
        def font_resources
          resources = []
          each_font_reference do |name, category|
            next unless name

            resources << FontResource.new(
              name: name.dup.freeze, category: category.dup.freeze,
            ).freeze
          end
          resources.uniq.freeze
        end

        # Counts stored operator names outside the vocabulary, including
        # literal containers. Pass include_unmodeled: true to count every
        # UnknownOperator node, including keywords without a registered class.
        # Procedure calls do not count their referenced body again.
        def unknown_operators(include_unmodeled: false)
          counts = Hash.new(0)
          each_stored_node do |node|
            next unless node.is_a?(UnknownOperator)
            next if !include_unmodeled && Vocabulary.entry(node.keyword)

            counts[node.keyword] += 1
          end
          counts
        end

        # A DSC keyword starts immediately after "%%". Continuations belong
        # to their preceding comment and are not counted separately.
        def unknown_dsc_keywords
          counts = Hash.new(0)
          dsc_comments.each do |comment|
            keyword = comment.text[/\A%%([^:\s]+)/, 1]
            next if keyword.nil? || keyword.start_with?("+")
            next if RECOGNISED_DSC_KEYWORDS.include?(keyword)
            next if Section::BOUNDARY.match?(keyword)

            counts[keyword] += 1
          end
          counts
        end

        def each_stored_node
          pending = [[body, 0]]
          until pending.empty?
            siblings, index = pending.pop
            next if index == siblings.length

            node = siblings[index]
            yield node, siblings, index
            pending << [siblings, index + 1]
            children = stored_children(node)
            pending << [children, 0] unless children.empty?
          end
        end

        def stored_children(node)
          case node
          when Literals::Procedure then node.body
          when Literals::ArrayLiteral then node.elements
          when Literals::Dictionary then node.entries.to_a.flatten(1)
          else []
          end
        end

        def each_font_reference(&block)
          each_stored_node do |node, nodes, index|
            case node
            when Operators::Font::Findfont, Operators::Font::Selectfont,
                 Operators::Font::Definefont
              next unless direct_reference?(node, nodes, index)

              yield literal_name(node.name), "Font"
            when Operators::Font::Findresource, Operators::Font::Defineresource
              named_resource(node, nodes, index, &block)
            when Operators::Font::Composefont
              composite_operands(node, nodes, index, &block)
            end
          end
        end

        def named_resource(node, nodes, index)
          return unless direct_reference?(node, nodes, index)

          category = literal_name(node.category)
          return unless %w[Font CIDFont CMap].include?(category)

          yield literal_name(node.name), category
        end

        def composite_operands(node, nodes, index, &block)
          return unless adjacent?(nodes, index, node.cid_fonts)

          children = descendant_names(node.cid_fonts)
          return unless children

          composite_names(node, nodes, index - 1, &block)
          children.each { |name| yield name, "CIDFont" }
        end

        def composite_names(node, nodes, index)
          return unless adjacent?(nodes, index, node.cmap)

          cmap = literal_name(node.cmap)
          return unless cmap

          if adjacent?(nodes, index - 1, node.name)
            yield literal_name(node.name), "Font"
          end
          yield cmap, "CMap"
        end
        private :each_stored_node, :stored_children, :each_font_reference,
                :named_resource, :composite_operands, :composite_names

        # Body DSC markers retain their source spelling, including spacing.
        class DSCMarker
          attr_reader :text, :keyword, :value

          def initialize(text)
            @text = text.dup.freeze
            first_line = text.partition("\n").first
            keyword, separator, value = first_line.partition(":")
            @keyword = keyword.strip.freeze
            @value = separator.empty? ? nil : value.strip.freeze
            freeze
          end
        end

        class Page < DSCMarker
          def label
            value&.sub(/\s+\d+\z/, "")
          end

          def ordinal
            value[/\s+(\d+)\z/, 1]&.to_i if value
          end
        end

        class Section < DSCMarker
          KEYWORDS = %w[
            BeginProlog EndProlog BeginSetup EndSetup
            BeginPageSetup EndPageSetup PageTrailer Trailer
            BeginResource EndResource BeginFont EndFont
            BeginDocument EndDocument
          ].freeze
          BOUNDARY = /\A(?:Begin|End)/
        end

        # DSC header: structured document structuring comments.
        class Header
          TEXT_FIELDS = {
            "Title" => :title, "Creator" => :creator,
            "CreationDate" => :creation_date
          }.freeze

          RESOURCE_FIELDS = {
            "DocumentFonts" => :document_fonts,
            "DocumentNeededResources" => :document_needed_resources,
            "DocumentProcessColors" => :document_process_colors,
            "DocumentCustomColors" => :document_custom_colors,
          }.freeze

          attr_reader :bounding_box, :hires_bounding_box, :title, :creator,
                      :creation_date, :pages, :page_count, :epsf,
                      :language_level, :custom, :comments,
                      :document_fonts, :document_needed_resources,
                      :document_process_colors, :document_custom_colors

          def initialize(bounding_box: nil, hires_bounding_box: nil, title: nil,
                         creator: nil, creation_date: nil, pages: nil,
                         page_count: nil, epsf: false, custom: {}, **dsc)
            @bounding_box = bounding_box
            @hires_bounding_box = hires_bounding_box
            @title = title
            @creator = creator
            @creation_date = creation_date
            @pages = pages
            @page_count = page_count
            @epsf = epsf
            @custom = custom.dup.freeze
            initialize_dsc(**dsc)
            freeze
          end

          # Unrecognised comments keep duplicates and order. Continuations are
          # separated by newlines in the value; nil means there was no colon.
          # After a colon-less comment, continuations remain separate "+"
          # entries.
          def initialize_dsc(language_level: nil, comments: [],
                             document_fonts: [], document_needed_resources: [],
                             document_process_colors: [],
                             document_custom_colors: [])
            @language_level = language_level
            @comments = copy_comments(comments)
            @document_fonts = document_fonts.dup.freeze
            # Each resource carries its type and any version and revision.
            @document_needed_resources =
              if document_needed_resources.first.is_a?(Array)
                copy_comments(document_needed_resources)
              else
                document_needed_resources.dup.freeze
              end
            @document_process_colors = document_process_colors.dup.freeze
            @document_custom_colors = document_custom_colors.dup.freeze
          end
          private :initialize_dsc

          def copy_comments(comments)
            comments.map do |pair|
              pair.map { |part| part&.dup&.freeze }.freeze
            end.freeze
          end
          private :copy_comments

          def with(**overrides)
            Header.new(**to_h, **overrides)
          end

          def to_h
            {
              bounding_box: bounding_box,
              hires_bounding_box: hires_bounding_box,
              title: title, creator: creator, creation_date: creation_date,
              pages: pages, page_count: page_count, epsf: epsf,
              language_level: language_level, custom: custom,
              comments: comments,
              document_fonts: document_fonts,
              document_needed_resources: document_needed_resources,
              document_process_colors: document_process_colors,
              document_custom_colors: document_custom_colors
            }
          end
        end

        # Named fields and structural markers. The builder also recognises
        # arbitrary Begin*/End* pairs as section boundaries.
        RECOGNISED_DSC_KEYWORDS = [
          "BoundingBox", "HiResBoundingBox", "Pages", "LanguageLevel",
          "EndComments", "EOF", "Page",
          *Header::TEXT_FIELDS.keys, *Header::RESOURCE_FIELDS.keys, *Section::KEYWORDS
        ].freeze
      end
    end
  end
end
