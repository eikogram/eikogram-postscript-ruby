# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::Source::Lexer do
  let(:ps) { Eikogram::Postscript }
  let(:invalid) { %w[<~v~> <~!z~> <~!~> <~uuuuu~> <~!!> <~] }

  %i[ruby native].each do |engine|
    context "with Level 2 ASCII85 strings on the #{engine} lexer" do
      before do
        skip "parsanol native engine unavailable" if engine == :native &&
          !Eikogram::Postscript::Source::NativeEngine.available?
      end

      it "decodes full and partial groups before show" do
        literal, operator = ps.parse("<~87cURD]i,~> show", engine: engine).body
        expect(literal).to be_a(ps::Model::Literals::StringLiteral)
        expect(literal.bytes).to eq("Hello W".b)
        expect(operator.keyword).to eq("show")
        expect(operator.text).to eq(literal)
      end

      it "expands z to four zero bytes" do
        program = ps.parse("<~z~> show", engine: engine)
        expect(program.body.last.text.bytes).to eq("\0".b * 4)
      end

      it "reads zero groups, whitespace and adjacent literals as binary" do
        tokens = ps.tokenize(" <~z\n!!~><~~>", engine: engine)
        expect(tokens.map(&:value)).to eq(["\0".b * 5, "".b])
        expect(tokens.map { |t| t.value.encoding }).to all(eq(Encoding::BINARY))
        expect(tokens.map(&:position)).to eq([[1, 2], [2, 5]])
      end

      it "rejects invalid digits, misplaced z, bad groups and missing ends" do
        invalid.each do |source|
          expect { ps.parse(source, engine: engine) }
            .to raise_error(ps::LexError)
        end
      end
    end
  end
end
