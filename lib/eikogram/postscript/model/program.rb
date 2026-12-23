# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      # Top-level program node. Carries DSC header (BoundingBox, Title,
      # etc.) and the body — an ordered list of statements, each either a
      # literal (Number/Name/String/Array/Procedure/Dictionary) or an
      # Operator instance.
      class Program
        attr_reader :header, :body, :dsc_comments

        # DSC keywords Source::AstBuilder reads into the Header (or skips
        # as structure). Any other keyword is counted by
        # #unknown_dsc_keywords.
        RECOGNISED_DSC_KEYWORDS = %w[
          BoundingBox HiResBoundingBox Title Creator CreationDate Pages
          LanguageLevel EndComments EOF
        ].freeze

        def initialize(header: Header.new, body: [], dsc_comments: [])
          @header = header
          @body = body
          @dsc_comments = dsc_comments.dup.freeze
          freeze
        end

        def with(header: nil, body: nil)
          Program.new(header: header || @header, body: body || @body,
                      dsc_comments: @dsc_comments)
        end

        def append(statement)
          with(body: @body + [statement])
        end

        def concat(statements)
          with(body: @body + statements)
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

        # Counts DSC keywords outside RECOGNISED_DSC_KEYWORDS, keyed by
        # the keyword without "%%" or ":". "%%+" continuation lines belong
        # to the comment they continue and are not counted.
        def unknown_dsc_keywords
          counts = Hash.new(0)
          dsc_comments.each do |comment|
            keyword = comment.text.delete_prefix("%%").strip[/\A[^:\s]+/]
            next if keyword.nil? || keyword == "+"
            next if RECOGNISED_DSC_KEYWORDS.include?(keyword)

            counts[keyword] += 1
          end
          counts
        end

        private

        def unknown_operator_children(node)
          case node
          when Literals::Procedure then node.body
          when Literals::ArrayLiteral then node.elements
          when Literals::Dictionary then node.entries.to_a.flatten(1)
          else []
          end
        end

        # DSC header: structured document structuring comments.
        class Header
          attr_reader :bounding_box, :hires_bounding_box, :title, :creator,
                      :creation_date, :pages, :page_count, :epsf,
                      :language_level, :custom

          def initialize(bounding_box: nil, hires_bounding_box: nil, title: nil,
                         creator: nil, creation_date: nil, pages: nil,
                         page_count: nil, epsf: false, language_level: nil,
                         custom: {})
            @bounding_box = bounding_box
            @hires_bounding_box = hires_bounding_box
            @title = title
            @creator = creator
            @creation_date = creation_date
            @pages = pages
            @page_count = page_count
            @epsf = epsf
            @language_level = language_level
            @custom = custom.dup.freeze
            freeze
          end

          def with(**overrides)
            Header.new(**to_h, **overrides)
          end

          def to_h
            {
              bounding_box: bounding_box,
              hires_bounding_box: hires_bounding_box,
              title: title, creator: creator, creation_date: creation_date,
              pages: pages, page_count: page_count, epsf: epsf,
              language_level: language_level, custom: custom
            }
          end
        end
      end
    end
  end
end
