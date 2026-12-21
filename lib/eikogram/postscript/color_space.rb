# frozen_string_literal: true

module Eikogram
  module Postscript
    # A declarative color space, without a conversion or execution policy.
    # Components counts numeric inputs; a Pattern's pattern dictionary is
    # separate. The original literal and all procedures remain available.
    class ColorSpace
      DEVICE_COMPONENTS = { "DeviceGray" => 1, "DeviceRGB" => 3,
                            "DeviceCMYK" => 4 }.freeze
      CIE_COMPONENTS = { "CIEBasedA" => 1, "CIEBasedABC" => 3,
                         "CIEBasedDEF" => 3, "CIEBasedDEFG" => 4 }.freeze

      attr_reader :literal, :family, :components, :alternate, :tint_transform,
                  :colorants, :base, :attributes, :process, :parameters,
                  :high_value, :lookup

      alias hival high_value

      def self.from_literal(literal)
        new(literal)
      end

      def initialize(literal)
        @literal = literal
        values = if literal.is_a?(Model::Literals::ArrayLiteral)
                   literal.elements
                 else
                   [literal]
                 end
        @family = name_value(values.first)
        @colorants = [].freeze
        read_family(values)
        freeze
      end

      # The DeviceN attributes Subtype name (e.g. "NChannel"), or nil.
      def subtype
        value = attributes && attributes["Subtype"]
        value.is_a?(Model::Literals::Name) ? value.value : nil
      end

      # Separation /All: marks every colorant, so conversion policy must
      # not treat it as an ordinary spot colorant.
      def all?
        family == "Separation" && colorants == ["All"]
      end

      # Separation /None: produces no marks on any device.
      def none?
        family == "Separation" && colorants == ["None"]
      end

      def ==(other)
        other.is_a?(ColorSpace) && other.literal == literal
      end
      alias eql? ==

      def hash
        literal.hash
      end

      private

      def read_family(values)
        if DEVICE_COMPONENTS.key?(family)
          require_length(values, 1)
          @components = DEVICE_COMPONENTS.fetch(family)
        elsif CIE_COMPONENTS.key?(family)
          require_length(values, 2)
          @parameters = dictionary(values[1])
          @components = CIE_COMPONENTS.fetch(family)
        else
          read_special_family(values)
        end
      end

      def read_special_family(values)
        case family
        when "Separation", "DeviceN" then read_tint_space(values)
        when "Indexed" then read_indexed(values)
        when "ICCBased" then read_icc(values)
        when "Pattern" then read_pattern(values)
        else
          raise ArgumentError, "unsupported color space: #{family}"
        end
      end

      def read_tint_space(values)
        require_tint_length(values)
        @colorants = read_colorants(values[1])
        @components = colorants.length
        @alternate = self.class.from_literal(values[2])
        @tint_transform = procedure(values[3])
        read_attributes(values[4]) if values.length == 5
      end

      def procedure(value)
        return value if value.is_a?(Model::Literals::Procedure)

        raise ArgumentError, "tint transform must be a Procedure"
      end

      def require_tint_length(values)
        max = family == "DeviceN" ? 5 : 4
        return if (4..max).cover?(values.length)

        raise ArgumentError, "#{family} expects #{4..max} entries"
      end

      def read_attributes(value)
        @attributes = dictionary(value)
        process_dict = attributes["Process"]
        return unless process_dict

        space_literal = dictionary(process_dict)["ColorSpace"]
        @process = self.class.from_literal(space_literal) if space_literal
      end

      def read_colorants(value)
        names = family == "DeviceN" ? array(value).elements : [value]
        raise ArgumentError, "colorants must not be empty" if names.empty?

        names.map { |name| colorant_value(name) }.freeze
      end

      def colorant_value(value)
        return value.value.dup.freeze if value.is_a?(Model::Literals::StringLiteral)

        name_value(value)
      end

      def read_indexed(values)
        require_length(values, 4)
        @components = 1
        @base = self.class.from_literal(values[1])
        @high_value = integer(values[2])
        unless (0..255).cover?(high_value)
          raise ArgumentError,
                "Indexed high value must be in 0..255"
        end

        @lookup = values[3]
      end

      def read_icc(values)
        require_length(values, 2)
        @parameters = dictionary(values[1])
        @components = integer(parameters["N"])
        unless [1, 3, 4].include?(components)
          raise ArgumentError, "ICC N must be 1, 3 or 4"
        end

        alternate_literal = parameters["Alternate"]
        if alternate_literal
          @alternate = self.class.from_literal(alternate_literal)
        end
      end

      def read_pattern(values)
        unless (1..2).cover?(values.length)
          raise ArgumentError,
                "Pattern expects an optional base space"
        end

        @base = self.class.from_literal(values[1]) if values.length == 2
        @components = base ? base.components : 0
      end

      def require_length(values, length)
        return if values.length == length

        raise ArgumentError, "#{family} expects #{length} entries"
      end

      def name_value(value)
        unless value.is_a?(Model::Literals::Name)
          raise ArgumentError,
                "color space name must be a Name"
        end

        value.value.dup.freeze
      end

      def array(value)
        unless value.is_a?(Model::Literals::ArrayLiteral)
          raise ArgumentError,
                "colorants must be an ArrayLiteral"
        end

        value
      end

      def dictionary(value)
        unless value.is_a?(Model::Literals::Dictionary)
          raise ArgumentError,
                "color space parameters must be a Dictionary"
        end

        value
      end

      def integer(value)
        number = value.is_a?(Model::Literals::Number) ? value.value : value
        unless number.is_a?(Integer)
          raise ArgumentError,
                "color space parameter must be an integer"
        end

        number
      end
    end
  end
end
