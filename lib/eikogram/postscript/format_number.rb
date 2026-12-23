# frozen_string_literal: true

module Eikogram
  module Postscript
    # Single source of truth for formatting numbers in both directions.
    #
    # - Integers print without a trailing ".0".
    # - Floats print to 4 decimals, trailing zeros stripped.
    # - -0, and any negative that rounds to zero at 4 decimals, prints as 0
    #   (so viewBoxes don't read "0 -0 100 100").
    # - +Inf / -Inf / NaN raise ArgumentError; callers should validate.
    module FormatNumber
      module_function

      def call(value)
        unless value.finite?
          raise ArgumentError,
                "non-finite number: #{value.inspect}"
        end

        normalized = value.round(4).zero? ? 0.0 : value
        return normalized.to_i.to_s if normalized == normalized.to_i

        text = format("%.4f", normalized).sub(/\.?0+$/, "")
        # A small negative that rounds to zero at 4 decimals prints "-0".
        text == "-0" ? "0" : text
      end
    end
  end
end
