# frozen_string_literal: true

module Eikogram
  module Postscript
    # PS domain model. Every value object that participates in the AST
    # or in round-trip is a Model::* class. The lexer emits Model::Token;
    # the parser emits Model::Program; the renderer / serializer consume
    # Model::Program.
    module Model
      autoload :Vocabulary, "eikogram/postscript/model/vocabulary"
      autoload :Token, "eikogram/postscript/model/token"
      autoload :Program, "eikogram/postscript/model/program"
      autoload :Literals, "eikogram/postscript/model/literals"
      autoload :Operator, "eikogram/postscript/model/operator"
      autoload :UnknownOperator, "eikogram/postscript/model/operators"
      autoload :InvokeProcedure, "eikogram/postscript/model/operators"
      autoload :Operators, "eikogram/postscript/model/operators"
    end
  end
end
