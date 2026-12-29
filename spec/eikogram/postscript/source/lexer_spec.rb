# frozen_string_literal: true

require "eikogram/postscript"

RSpec.describe Eikogram::Postscript::Source::Lexer do
  def lex(src)
    Eikogram::Postscript::Source::Lexer.tokenize(src)
  end

  it "tokenizes numbers and operators" do
    tokens = lex("10 20 moveto")
    expect(tokens.map(&:type)).to eq(%i[number number operator])
    expect(tokens.map(&:value)).to eq(%w[10 20 moveto])
  end

  it "preserves % characters inside string literals" do
    tokens = lex("(100% off) show")
    expect(tokens[0].type).to eq(:string)
    expect(tokens[0].value).to eq("100% off")
  end

  describe "literal string values" do
    it "are ASCII-8BIT for ASCII-only content" do
      value = lex("(abc)")[0].value
      expect(value.encoding).to eq(Encoding::BINARY)
      expect(value).to eq("abc")
    end

    it "gives the octal escape's byte in ASCII-8BIT for '(caf\\351)'" do
      value = lex('(caf\351)')[0].value
      expect(value.encoding).to eq(Encoding::BINARY)
      expect(value.bytes).to eq([0x63, 0x61, 0x66, 0xE9])
    end

    it "keeps UTF-8 source bytes as they are, in ASCII-8BIT" do
      value = lex("(café)")[0].value
      expect(value.encoding).to eq(Encoding::BINARY)
      expect(value).to eq("café".b)
    end

    it "decodes escapes the same way from decode_string" do
      value = described_class.decode_string('a\n\(\101\7')
      expect(value).to eq("a\n(A\a".b)
      expect(value.encoding).to eq(Encoding::BINARY)
    end
  end

  it "captures DSC comments" do
    tokens = lex("%!PS-Adobe-3.0\n%%BoundingBox: 0 0 100 100\n")
    dsc = tokens.select { |t| t.type == :dsc }
    expect(dsc.length).to eq(1)
    expect(dsc.first.value).to eq("BoundingBox: 0 0 100 100")
  end

  it "skips ordinary line comments" do
    tokens = lex("% this is a comment\n10 20 add")
    expect(tokens.none? { |t| t.type == :dsc }).to be true
    expect(tokens.map(&:type)).to eq(%i[number number operator])
  end

  it "tokenizes name literals (leading slash)" do
    tokens = lex("/foo 5 def")
    expect(tokens[0].type).to eq(:name)
    expect(tokens[0].value).to eq("foo")
    expect(tokens[0].literal).to be true
  end

  it "tokenizes hex strings" do
    tokens = lex("<DEADBEEF>")
    expect(tokens[0].type).to eq(:hexstring)
    expect(tokens[0].value).to eq("DEADBEEF")
  end

  it "keeps two-byte CID codes in order, including leading zeros" do
    token = lex("<0001 80FF>").first
    expect(token.value.encoding).to eq(Encoding::BINARY)
    expect(token.value).to eq("000180FF")

    literal = Eikogram::Postscript::Model::Literals::HexLiteral.new(token.value)
    expect(literal.bytes.encoding).to eq(Encoding::BINARY)
    expect(literal.bytes.unpack("n*")).to eq([1, 0x80FF])
  end

  it "rejects a ')' outside a string literal" do
    expect { lex("1 2\n  ) add") }.to raise_error(
      Eikogram::Postscript::LexError, "unbalanced ')' outside a string literal"
    ) { |error| expect(error.source_position).to eq([2, 3]) }
  end

  it "rejects a lone '>', which is no token in PostScript" do
    expect do
      lex("1 > 2")
    end.to raise_error(Eikogram::Postscript::LexError,
                       "unexpected '>'") { |error|
             expect(error.source_position).to eq([1, 3])
           }
  end

  it "rejects a byte that is no hex digit inside a hex string" do
    expect { lex("<4g>") }.to raise_error(
      Eikogram::Postscript::LexError, "invalid hex digit \"g\" in a hex string"
    ) { |error| expect(error.source_position).to eq([1, 3]) }
  end

  it "keeps whitespace and odd digit counts inside hex strings" do
    tokens = lex("< 4f\n4B\t00 >")
    expect(tokens[0].type).to eq(:hexstring)
    expect(tokens[0].value).to eq("4f4B00")
  end

  it "tokenizes dict delimiters" do
    tokens = lex("<< /A 1 /B 2 >>")
    types = tokens.map(&:type)
    expect(types.first).to eq(:dict_open)
    expect(types.last).to eq(:dict_close)
  end

  it "positions adjacent delimiters and words at their opening byte" do
    tokens = lex("{1}[2]<<>>name")

    expected = [
      ["{", 1, 1], ["1", 1, 2], ["}", 1, 3],
      ["[", 1, 4], ["2", 1, 5], ["]", 1, 6],
      ["<<", 1, 7], [">>", 1, 9], ["name", 1, 11]
    ]
    expect(tokens.map { |t| [t.value, t.line, t.column] }).to eq(expected)
  end

  it "counts delimiter columns in bytes across LF and CRLF lines" do
    tokens = lex("(é){}\r\n[]\n(é)<<\n>>")

    expected = [
      ["é".b, 1, 1], ["{", 1, 5], ["}", 1, 6],
      ["[", 2, 1], ["]", 2, 2],
      ["é".b, 3, 1], ["<<", 3, 5], [">>", 4, 1]
    ]
    expect(tokens.map { |t| [t.value, t.line, t.column] }).to eq(expected)
  end
end
