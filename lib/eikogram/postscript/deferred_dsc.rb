# frozen_string_literal: true

module Eikogram
  module Postscript
    # Parsing and serialization must agree on which trailer value supplies
    # each (atend) declaration, even after a caller edits the program.
    module DeferredDsc
      BOX = /\A(HiResBoundingBox|BoundingBox):\s*
             ((?:[\d.eE+-]+\s+){3}[\d.eE+-]+)\z/x

      module_function

      def resolve(comments, body)
        keys = comments.filter_map { |key, value| key if value == "(atend)" }
        return {} if keys.empty?

        values = {}
        each_trailer_marker(body) do |marker|
          key = marker.keyword
          next unless keys.include?(key)

          values[key] ||= numeric_fields(marker.text.partition("\n").first)
        end
        values.compact
      end

      def each_trailer_marker(body)
        in_trailer = false
        each_document_marker(body) do |node|
          break if node.keyword == "EOF" && node.value.nil?

          in_trailer = true if node.keyword == "Trailer" && node.value.nil?
          yield node if in_trailer
        end
      end

      def each_document_marker(body)
        depth = 0
        body.each do |node|
          next unless node.is_a?(Model::Program::DSCMarker)

          case node.keyword
          when "BeginDocument" then depth += 1
          when "EndDocument" then depth = [depth - 1, 0].max
          else
            yield node if depth.zero?
          end
        end
      end

      def numeric_fields(text)
        case text.strip
        when BOX
          keyword, coords = ::Regexp.last_match.captures
          field = keyword == "BoundingBox" ? :bounding_box : :hires_bounding_box
          { field => coords.split.map { |coord| Source.finite_float(coord) } }
        when /\APages:\s*(\d+)(?:\s+(\d+))?\z/
          count, order = ::Regexp.last_match.captures
          { page_count: count.to_i, pages: order&.to_i }
        end
      end
    end
    private_constant :DeferredDsc
  end
end
