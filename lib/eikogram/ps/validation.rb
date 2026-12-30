# frozen_string_literal: true

module Eikogram
  module Ps
    # Checks on the typed PostScript model.
    module Validation
      autoload :Grammar, "eikogram/ps/validation/grammar"
      autoload :Levels, "eikogram/ps/validation/levels"
      autoload :Vocabulary, "eikogram/ps/validation/vocabulary"
    end
  end
end
