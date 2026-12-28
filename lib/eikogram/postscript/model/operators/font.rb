# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      module Operators
        # Font and text operators. These cover the subset of PLRM §5
        # needed to round-trip basic SVG `<text>` content; richer
        # font metrics (kerning, ligatures, glyph substitution) are
        # tracked in TODO.roadmap/20-font-and-text.md.
        module Font
          # Pushes a font dictionary onto the stack by name. +name+ is
          # the PostScript font name (e.g. "Helvetica"). The visitor
          # pushes a Font value object.
          class Findfont < Operator
            register_as "findfont", consumes: 1, produces: 1
            attr_reader :name

            def initialize(name:)
              @name = name
              freeze
            end

            def self.from_operands(stack)
              new(name: stack.pop)
            end
          end

          # Either keyword accepts a point size or transformation matrix.
          class Selectfont < Operator
            register_as "selectfont", consumes: 2, produces: 0
            attr_reader :name, :scale
            alias size scale

            UNSET = Object.new.freeze
            private_constant :UNSET

            def initialize(name:, scale: UNSET, size: UNSET)
              if scale.equal?(UNSET) == size.equal?(UNSET)
                raise ArgumentError, "provide exactly one of scale: or size:"
              end

              @name = name
              @scale = scale.equal?(UNSET) ? size : scale
              freeze
            end

            def operand_values = [name, scale]

            def self.from_operands(stack)
              scale = stack.pop
              new(name: stack.pop, scale: scale)
            end
          end

          class Definefont < Operator
            register_as "definefont", consumes: 2, produces: 1
            attr_reader :name, :font

            def initialize(name:, font:)
              @name = name
              @font = font
              freeze
            end

            def operand_values = [name, font]

            def self.from_operands(stack)
              font = stack.pop
              new(name: stack.pop, font: font)
            end
          end

          # The resource operators are modeled in Resource; font code reaches
          # them under these names.
          Findresource = Resource::Findresource
          Defineresource = Resource::Defineresource

          class Composefont < Operator
            register_as "composefont", consumes: 3, produces: 1
            attr_reader :name, :cmap, :cid_fonts

            def initialize(name:, cmap:, cid_fonts:)
              @name = name
              @cmap = cmap
              @cid_fonts = cid_fonts
              freeze
            end

            def operand_values = [name, cmap, cid_fonts]

            def self.from_operands(stack)
              cid_fonts = stack.pop
              cmap = stack.pop
              new(name: stack.pop, cmap: cmap, cid_fonts: cid_fonts)
            end

            # An array can mix direct names, lookups and computed descendants.
            # Keep placeholders for computed results so later operators consume
            # the right entries without evaluating the PostScript.
            def direct_cid_fonts
              descendant_values.grep_v(Operator)
            end

            def cid_font_operands
              descendant_values.filter_map do |value|
                case value
                when Findresource, Defineresource
                  value.name if cid_category?(value.category)
                else value
                end
              end
            end

            private

            def cid_category?(category)
              case category
              when Literals::Name
                category.literal? && category.value == "CIDFont"
              when Literals::StringLiteral then category.value == "CIDFont"
              else category == "CIDFont"
              end
            end

            def descendant_values
              case cid_fonts
              when Array, Literals::ArrayLiteral
                cid_fonts.any?(Operator) ? unconsumed_names : cid_fonts
              else []
              end
            end

            def unconsumed_names
              values = []
              cid_fonts.each do |item|
                case item
                when Stack::Dup then values << values.last
                when Stack::Exch then values.concat(values.pop(2).reverse)
                when Operator then apply_stack_effect(values, item)
                else values << item
                end
              end
              values.compact
            end

            def apply_stack_effect(values, operator)
              # A bare dictionary name can supply a descendant at runtime.
              return values << nil if operator.is_a?(UnknownOperator)

              values.pop(operator.class.consumes.to_i)
              case operator
              when Findresource, Defineresource then values << operator
              else operator.class.produces.to_i.times { values << nil }
              end
            end
          end

          # Returns a new font dictionary scaled to the given size.
          class Scalefont < Operator
            register_as "scalefont", consumes: 2, produces: 1
            attr_reader :font, :size

            def initialize(font:, size:)
              @font = font
              @size = size
              freeze
            end

            def self.from_operands(stack)
              size = stack.pop_number
              font = stack.pop
              new(font: font, size: size)
            end
          end

          # Installs the font dictionary as the current font.
          class Setfont < Operator
            register_as "setfont", consumes: 1, produces: 0
            attr_reader :font

            def initialize(font:)
              @font = font
              freeze
            end

            def self.from_operands(stack)
              new(font: stack.pop)
            end
          end

          class Rootfont < Operator
            register_as "rootfont", produces: 1
          end

          class Findencoding < Operator
            register_as "findencoding", consumes: 1, produces: 1
            attr_reader :key

            def initialize(key:)
              @key = key
              freeze
            end

            def self.from_operands(stack)
              new(key: stack.pop)
            end
          end

          # Horizontal and vertical widths, bounding box and origin vector.
          class Setcachedevice2 < Operator
            register_as "setcachedevice2", consumes: 10
            attr_reader :w0x, :w0y, :llx, :lly, :urx, :ury, :w1x, :w1y, :vx, :vy

            def initialize(w0x:, w0y:, llx:, lly:, urx:, ury:, w1x:, w1y:, vx:,
vy:)
              @w0x = w0x
              @w0y = w0y
              @llx = llx
              @lly = lly
              @urx = urx
              @ury = ury
              @w1x = w1x
              @w1y = w1y
              @vx = vx
              @vy = vy
              freeze
            end

            def self.from_operands(stack)
              w0x, w0y, llx, lly, urx, ury, w1x, w1y, vx, vy =
                Array.new(consumes) { stack.pop_number }.reverse
              new(w0x: w0x, w0y: w0y, llx: llx, lly: lly, urx: urx, ury: ury,
                  w1x: w1x, w1y: w1y, vx: vx, vy: vy)
            end
          end

          class Glyphshow < Operator
            register_as "glyphshow", consumes: 1
            attr_reader :name

            def initialize(name:)
              @name = name
              freeze
            end

            def self.from_operands(stack)
              new(name: stack.pop)
            end
          end

          # Both axes accept a displacement array or an encoded number string.
          class DisplacementShow < Operator
            attr_reader :text, :displacements

            def initialize(text:, displacements:)
              @text = text
              @displacements = displacements
              freeze
            end

            def self.from_operands(stack)
              displacements = stack.pop
              new(text: stack.pop, displacements: displacements)
            end
          end

          class Xshow < DisplacementShow
            register_as "xshow", consumes: 2
          end

          class Yshow < DisplacementShow
            register_as "yshow", consumes: 2
          end

          class Cshow < Operator
            register_as "cshow", consumes: 2
            attr_reader :procedure, :text

            def initialize(procedure:, text:)
              @procedure = procedure
              @text = text
              freeze
            end

            def self.from_operands(stack)
              text = stack.pop
              new(procedure: stack.pop, text: text)
            end
          end

          # Renders +text+ at the current point using the current font.
          class Show < Operator
            register_as "show", consumes: 1, produces: 0
            attr_reader :text

            def initialize(text:)
              @text = text
              freeze
            end

            def self.from_operands(stack)
              new(text: stack.pop)
            end
          end

          # Moves to (x, y) and renders +text+ (PLRM §5.5 xyshow
          # variant not implemented here).
          class Xyshow < Operator
            register_as "xyshow"
            attr_reader :text, :dx, :dy

            def initialize(text:, dx:, dy:)
              @text = text
              @dx = dx
              @dy = dy
              freeze
            end

            def self.from_operands(stack)
              dy = stack.pop
              dx = stack.pop
              text = stack.pop
              new(text: text, dx: dx, dy: dy)
            end
          end

          # Returns the width of +text+ under the current font (in
          # thousandths of a unit, divided by 1000). The visitor
          # pushes [x, y] onto the stack.
          class Stringwidth < Operator
            register_as "stringwidth"
            attr_reader :text

            def initialize(text:)
              @text = text
              freeze
            end

            def self.from_operands(stack)
              new(text: stack.pop)
            end
          end

          # Appends glyph outlines for +text+ to the current path
          # (PLRM charpath).
          class Charpath < Operator
            register_as "charpath"
            attr_reader :text, :stroke

            def initialize(text:, stroke:)
              @text = text
              @stroke = stroke
              freeze
            end

            def self.from_operands(stack)
              stroke = stack.pop
              text = stack.pop
              new(text: text, stroke: stroke)
            end
          end
        end
      end
    end
  end
end
