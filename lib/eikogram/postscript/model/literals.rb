# frozen_string_literal: true

module Eikogram
  module Postscript
    module Model
      # PS literal value objects. Each is immutable, has value equality,
      # and knows how to (a) emit itself to a serializer and (b) be
      # visited by a renderer. They never carry executable behaviour —
      # they are data.
      module Literals
        autoload :Number, "eikogram/postscript/model/literals/number"
        autoload :Name, "eikogram/postscript/model/literals/name"
        autoload :StringLiteral, "eikogram/postscript/model/literals/string"
        autoload :HexLiteral, "eikogram/postscript/model/literals/hex"
        autoload :ArrayLiteral, "eikogram/postscript/model/literals/array"
        autoload :Procedure, "eikogram/postscript/model/literals/procedure"
        autoload :Dictionary, "eikogram/postscript/model/literals/dictionary"
      end
    end
  end
end
