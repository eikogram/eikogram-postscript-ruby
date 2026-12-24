# frozen_string_literal: true

module Eikogram
  module Postscript
    # A simple font's byte-to-glyph-name vector for inspecting show strings.
    # This does not select a font, decode Unicode or check glyph availability.
    class FontEncoding
      attr_reader :vector

      def initialize(names)
        unless names.size <= 256 && names.all?(String)
          raise ArgumentError, "expected up to 256 glyph names"
        end

        # Unary minus reuses frozen strings without freezing the caller's names.
        @vector = names.map(&:-@).fill(".notdef", names.size...256).freeze
        freeze
      end

      # Accept a parsed StringLiteral's binary bytes or an array of byte codes.
      def glyph_names(bytes)
        codes = bytes.is_a?(String) ? bytes.each_byte : bytes
        codes.map { |code| vector[byte(code)] }
      end

      def with_overrides(overrides)
        names = vector.dup
        overrides.each do |code, name|
          names[byte(code)] = name
        end
        self.class.new(names)
      end

      def ==(other)
        other.is_a?(FontEncoding) && vector == other.vector
      end
      alias eql? ==

      def hash
        vector.hash
      end

      # PostScript Language Reference, 3rd ed., Appendix E.5–E.7.
      # Both vectors use these names at 32–126 except for Latin-1's minus.
      common = Array.new(32, ".notdef") + %w[
        space exclam quotedbl numbersign dollar percent ampersand quoteright
        parenleft parenright asterisk plus comma hyphen period slash
        zero one two three four five six seven
        eight nine colon semicolon less equal greater question
        at A B C D E F G
        H I J K L M N O
        P Q R S T U V W
        X Y Z bracketleft backslash bracketright asciicircum underscore
        quoteleft a b c d e f g
        h i j k l m n o
        p q r s t u v w
        x y z braceleft bar braceright asciitilde
      ]
      standard = common.dup.fill(".notdef", 127...160) + %w[
        .notdef exclamdown cent sterling fraction yen florin section
        currency quotesingle quotedblleft guillemotleft
        guilsinglleft guilsinglright fi fl
        .notdef endash dagger daggerdbl periodcentered .notdef paragraph bullet
        quotesinglbase quotedblbase quotedblright guillemotright
        ellipsis perthousand .notdef questiondown
        .notdef grave acute circumflex tilde macron breve dotaccent
        dieresis .notdef ring cedilla .notdef hungarumlaut ogonek caron
        emdash .notdef .notdef .notdef .notdef .notdef .notdef .notdef
        .notdef .notdef .notdef .notdef .notdef .notdef .notdef .notdef
        .notdef AE .notdef ordfeminine .notdef .notdef .notdef .notdef
        Lslash Oslash OE ordmasculine .notdef .notdef .notdef .notdef
        .notdef ae .notdef .notdef .notdef dotlessi .notdef .notdef
        lslash oslash oe germandbls .notdef .notdef .notdef .notdef
      ]
      latin1 = common.fill(".notdef", 127...144) + %w[
        dotlessi grave acute circumflex tilde macron breve dotaccent
        dieresis .notdef ring cedilla .notdef hungarumlaut ogonek caron
        space exclamdown cent sterling currency yen brokenbar section
        dieresis copyright ordfeminine guillemotleft
        logicalnot hyphen registered macron
        degree plusminus twosuperior threesuperior
        acute mu paragraph periodcentered
        cedilla onesuperior ordmasculine guillemotright
        onequarter onehalf threequarters questiondown
        Agrave Aacute Acircumflex Atilde Adieresis Aring AE Ccedilla
        Egrave Eacute Ecircumflex Edieresis Igrave Iacute Icircumflex Idieresis
        Eth Ntilde Ograve Oacute Ocircumflex Otilde Odieresis multiply
        Oslash Ugrave Uacute Ucircumflex Udieresis Yacute Thorn germandbls
        agrave aacute acircumflex atilde adieresis aring ae ccedilla
        egrave eacute ecircumflex edieresis igrave iacute icircumflex idieresis
        eth ntilde ograve oacute ocircumflex otilde odieresis divide
        oslash ugrave uacute ucircumflex udieresis yacute thorn ydieresis
      ]
      latin1[45] = "minus"
      STANDARD = Ractor.make_shareable(new(standard))
      ISO_LATIN1 = Ractor.make_shareable(new(latin1))

      private

      def byte(code)
        return code if code.is_a?(Integer) && code.between?(0, 255)

        raise ArgumentError, "expected a byte code"
      end
    end
  end
end
