# frozen_string_literal: true

module Eikogram
  module Ps
    # PS domain model. Every value object that participates in the AST
    # or in round-trip is a Model::* class. The lexer emits Model::Token;
    # the parser emits Model::Program; the renderer / serializer consume
    # Model::Program.
    module Model
      autoload :Vocabulary, "eikogram/ps/model/vocabulary"
      autoload :Token, "eikogram/ps/model/token"
      autoload :Program, "eikogram/ps/model/program"
      autoload :Literals, "eikogram/ps/model/literals"
      autoload :Operator, "eikogram/ps/model/operator"
      autoload :UnknownOperator, "eikogram/ps/model/operators"
      autoload :InvokeProcedure, "eikogram/ps/model/operators"
      autoload :Operators, "eikogram/ps/model/operators"
    end
  end
end
