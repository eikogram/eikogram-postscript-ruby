# frozen_string_literal: true

module Eikogram
  module Ps
    # A declarative color space, without a conversion or execution policy.
    # Components counts numeric inputs; a Pattern's pattern dictionary is
    # separate. The original literal and all procedures remain available.
    class ColorSpace
      DEVICE_COMPONENTS = { "DeviceGray" => 1, "DeviceRGB" => 3,
                            "DeviceCMYK" => 4 }.freeze
      DEVICE_BY_SIZE = { 1 => "DeviceGray", 3 => "DeviceRGB",
                         4 => "DeviceCMYK" }.freeze
      CIE_COMPONENTS = { "CIEBasedA" => 1, "CIEBasedABC" => 3,
                         "CIEBasedDEF" => 3, "CIEBasedDEFG" => 4 }.freeze

      attr_reader :literal, :family, :components, :alternate, :tint_transform,
                  :colorants, :base, :parameters, :high_value, :lookup,
                  :attributes, :process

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

      # Conversion-policy classification: :device, :cie, :icc, :special
      # (Separation/DeviceN), :indexed or :pattern.
      def policy_class
        if DEVICE_COMPONENTS.key?(family) then :device
        elsif CIE_COMPONENTS.key?(family) then :cie
        elsif family == "ICCBased" then :icc
        elsif %w[Separation DeviceN].include?(family) then :special
        elsif family == "Indexed" then :indexed
        else :pattern
        end
      end

      # Walks alternate/base down to a device color space. CIE and ICC spaces
      # without an alternate fall back to the device family of equal size.
      # Returns nil for a Pattern without a base.
      def device_fallback
        return self if policy_class == :device

        next_space = alternate || base
        return next_space.device_fallback if next_space

        name = DEVICE_BY_SIZE[components] unless policy_class == :pattern
        return unless name

        self.class.from_literal(Model::Literals::Name.new(name, literal: true))
      end

      # Names of the DeviceN NChannel /Process /Components, or [].
      def process_colorants
        process = attribute_dictionary("Process")
        names = process && process["Components"]
        return [].freeze unless names.is_a?(Model::Literals::ArrayLiteral)

        names.elements.map { |name| colorant_value(name) }.freeze
      end

      # Names of the DeviceN NChannel /Colorants dictionary, or [].
      def spot_colorants
        spots = attribute_dictionary("Colorants")
        return [].freeze unless spots

        spots.entries.keys.map { |key| key.to_s.dup.freeze }.freeze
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
        values = drop_bind_operator(values)
        read_tint_length(values)
        @colorants = read_colorants(values[1])
        @components = colorants.length
        @alternate = self.class.from_literal(values[2])
        @tint_transform = procedure(values[3])
        read_process
      end

      # bind leaves the procedure on the stack. Keep it in the source literal.
      def drop_bind_operator(values)
        return values unless values[4].is_a?(Model::Operator) &&
          values[4].keyword == "bind"

        values.take(4) + values.drop(5)
      end

      def procedure(value)
        return value if value.is_a?(Model::Literals::Procedure)

        raise ArgumentError, "tint transform must be a Procedure"
      end

      # The NChannel /Process /ColorSpace, parsed as a ColorSpace.
      def read_process
        space_literal = attribute_dictionary("Process")&.[]("ColorSpace")
        @process = self.class.from_literal(space_literal) if space_literal
      end

      def read_tint_length(values)
        if family == "DeviceN" && values.length == 5
          @attributes = dictionary(values[4])
        else
          require_length(values, 4)
        end
      end

      def attribute_dictionary(key)
        value = attributes && attributes[key]
        value if value.is_a?(Model::Literals::Dictionary)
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
