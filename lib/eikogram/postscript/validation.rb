# frozen_string_literal: true

module Eikogram
  module Postscript
    # Checks on the typed PostScript model.
    module Validation
      autoload :Grammar, "eikogram/postscript/validation/grammar"
      autoload :Levels, "eikogram/postscript/validation/levels"
      autoload :Vocabulary, "eikogram/postscript/validation/vocabulary"
    end
  end
end
