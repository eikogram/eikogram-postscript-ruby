# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      # Top-level program node. Carries DSC header (BoundingBox, Title,
      # etc.) and the body — an ordered list of statements, each either a
      # literal (Number/Name/String/Array/Procedure/Dictionary) or an
      # Operator instance, with DSC markers and inline data in source order.
      class Program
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

        # Counts stored unknown-operator nodes, including literal containers.
        # Procedure calls do not count their referenced body again.
        def unknown_operators
          counts = Hash.new(0)
          pending = body.dup
          until pending.empty?
            node = pending.pop
            case node
            when UnknownOperator
              counts[node.keyword] += 1
            else
              pending.concat(unknown_operator_children(node))
            end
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

        def unknown_operator_children(node)
          case node
          when Literals::Procedure then node.body
          when Literals::ArrayLiteral then node.elements
          when Literals::Dictionary then node.entries.to_a.flatten(1)
          else []
          end
        end
        private :unknown_operator_children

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
