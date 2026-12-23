# frozen_string_literal: true

require "eikogram/postscript"

RSpec.describe Eikogram::Postscript::Source::AstBuilder do
  def parse(src)
    Eikogram::Postscript::Source.parse(src)
  end

  {
    "{ { 1 }" => [3, "unbalanced procedure braces"],
    "[ [1]" => [3, "unbalanced array_close"],
    "<< /key << /nested 1 >>" => [3, "unbalanced dict_close"],
  }.each do |source, (column, message)|
    it "positions #{message} at the opening token" do
      expect { parse("% heading\n  #{source}") }
        .to raise_error(Eikogram::Postscript::SyntaxError, message) { |error|
          expect(error.source_position).to eq([2, column])
        }
    end
  end

  let(:composite_source) do
    <<~PS
      1
      %%Before
      {
        %%Procedure
        [
          %%Array
          << /Value 2
            %%Dictionary
          >>
        ]
        %%ProcedureEnd
      }
      %%After
      3
    PS
  end
  let(:font_resource_source) do
    <<~PS
      %%BeginResource: font EmbeddedFace
      /EmbeddedFace 1 def
      %%EndResource
      %%Custom: repeated
      /Helvetica findfont
      %%Custom: repeated
      pop
      %%EOF
    PS
  end

  it "finds each adjacent token by its exact line and byte column" do
    tokens = Eikogram::Postscript::Source::Lexer.tokenize("{1}[2]<<>>name\n{3}[4]<<>>name")
    builder = described_class.new(tokens)
    columns = [1, 2, 3, 4, 5, 6, 7, 9, 11]
    positions = [1, 2].flat_map do |line|
      columns.map { |column| [line, column] }
    end

    tokens.each_with_index do |token, index|
      expect(builder.send(:token_position, token)).to eq(positions[index])
      expect(builder.send(:find_index, positions[index])).to eq(index)
    end
    expect(builder.send(:find_index, [1, 8])).to eq(tokens.length)
  end

  it "builds adjacent composites at repeated columns on different lines" do
    program = parse("{1}{2}\n[3][4]")

    expect(program.body.map { |node| node.map(&:value) }).to eq([[1], [2], [3], [4]])
  end

  it "keeps font resource comments in source order before a later findfont" do
    program = parse(font_resource_source)
    expect(program.dsc_comments.map { |c| [c.text, c.body_index] }).to eq(
      [["%%BeginResource: font EmbeddedFace", 0], ["%%EndResource", 3],
       ["%%Custom: repeated", 3], ["%%Custom: repeated", 5],
       ["%%EOF", program.body.size]],
    )
    expect(program.body[4]).to be_a(Eikogram::Postscript::Model::Operators::Font::Findfont)
    expect(program.body.size).to eq(6)
  end

  it "assigns nested composite comments to their top-level composite's index" do
    program = parse(composite_source)
    expect(program.dsc_comments.map { |c| [c.text, c.body_index] }).to eq(
      [["%%Before", 1], ["%%Procedure", 1], ["%%Array", 1],
       ["%%Dictionary", 1], ["%%ProcedureEnd", 1], ["%%After", 2]],
    )
  end

  it "retains raw comment spacing while preserving header and custom handling" do
    source = "%% Title: Example  \n%%Pages: 2 1\n%%LanguageLevel: 2\n" \
             "%%Custom: value  \n%%EndComments\n%%EOF\n"
    program = parse(source)

    expect(program.dsc_comments.map(&:text)).to eq(source.lines.map(&:chomp))
    expect(program.header.title).to eq("Example")
    expect(program.header.page_count).to eq(2)
    expect(program.header.pages).to eq(1)
    expect(program.header.language_level).to eq(2)
    expect(program.header.custom).to eq("Custom: value" => true)
  end

  it "captures BoundingBox in header" do
    program = parse("%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 100 100\nshowpage\n")
    expect(program.header.bounding_box).to eq([0.0, 0.0, 100.0, 100.0])
  end

  it "sets page_count from the single-number %%Pages form" do
    program = parse("%%Pages: 1\n")
    expect(program.header.page_count).to eq(1)
    expect(program.header.pages).to be_nil
    expect(program.header.custom).to be_empty
  end

  it "resolves (atend) header values from the trailer" do
    program = parse("%%BoundingBox: (atend)\n%%HiResBoundingBox: (atend)\n" \
                    "%%Pages: (atend)\n%%EndComments\nshowpage\n%%Trailer\n" \
                    "%%BoundingBox: 0 0 612 792\n%%HiResBoundingBox: 0 0 611.5 792\n" \
                    "%%Pages: 3\n%%EOF\n")
    expect(program.header.bounding_box).to eq([0.0, 0.0, 612.0, 792.0])
    expect(program.header.hires_bounding_box).to eq([0.0, 0.0, 611.5, 792.0])
    expect(program.header.page_count).to eq(3)
    expect(program.header.custom).to eq("Trailer" => true)
  end

  it "leaves (atend) header fields unset when no trailer value follows" do
    program = parse("%%BoundingBox: (atend)\n%%Pages: (atend)\n")
    expect(program.header.bounding_box).to be_nil
    expect(program.header.page_count).to be_nil
    expect(program.header.custom).to be_empty
  end

  it "captures HiResBoundingBox when present" do
    program = parse("%%HiResBoundingBox: 0.0 0.0 99.5 99.5\n")
    expect(program.header.hires_bounding_box).to eq([0.0, 0.0, 99.5, 99.5])
  end

  it "builds Moveto from operands" do
    program = parse("10 20 moveto\n")
    op = program.body.last
    expect(op).to be_a(Eikogram::Postscript::Model::Operators::Path::Moveto)
    expect(op.x).to eq(10)
    expect(op.y).to eq(20)
  end

  it "builds Setrgbcolor from operands" do
    program = parse("1 0 0 setrgbcolor\n")
    op = program.body.last
    expect(op.red).to eq(1)
    expect(op.green).to eq(0)
    expect(op.blue).to eq(0)
  end

  it "captures Procedure as a literal node" do
    program = parse("{ 10 20 moveto }\n")
    proc = program.body.first
    expect(proc).to be_a(Eikogram::Postscript::Model::Literals::Procedure)
    # Procedure body has Number, Number, Moveto in source order.
    expect(proc.body.length).to eq(3)
    expect(proc.body.last).to be_a(Eikogram::Postscript::Model::Operators::Path::Moveto)
  end

  it "captures InvokeProcedure when def'd name is invoked" do
    program = parse("/foo { 10 10 moveto } def\nfoo\n")
    inv = program.body.last
    expect(inv).to be_a(Eikogram::Postscript::Model::InvokeProcedure)
    expect(inv.name).to eq("foo")
  end

  it "preserves unknown operators" do
    program = parse("nonsense_operator\n")
    op = program.body.first
    expect(op).to be_a(Eikogram::Postscript::Model::UnknownOperator)
    expect(op.keyword).to eq("nonsense_operator")
  end

  it "keeps a dictionary literal in the program body" do
    program = parse("<< /PageSize [612 792] >> setpagedevice\n")

    dict = program.body.first
    expect(dict).to be_a(Eikogram::Postscript::Model::Literals::Dictionary)
    expect(dict["PageSize"]).to eq(Eikogram::Postscript::Model::Literals::ArrayLiteral.new([
                                                                                             Eikogram::Postscript::Model::Literals::Number.new(612),
                                                                                             Eikogram::Postscript::Model::Literals::Number.new(792),
                                                                                           ]))
    expect(program.body.last.keyword).to eq("setpagedevice")
  end

  it "keeps procedures inside dictionary entries" do
    program = parse("/d << /p { 1 2 add } >> def\n")

    dict = program.body[1]
    expect(dict).to be_a(Eikogram::Postscript::Model::Literals::Dictionary)
    expect(dict["p"]).to be_a(Eikogram::Postscript::Model::Literals::Procedure)
    expect(program.body.last).to be_a(Eikogram::Postscript::Model::Operators::Dictionary::Def)
  end

  it "keeps operators inside array literals" do
    program = parse("[ 1 2 add ] pop\n")

    array = program.body.first
    expect(array).to be_a(Eikogram::Postscript::Model::Literals::ArrayLiteral)
    expect(array.length).to eq(3)
    expect(array[0]).to eq(Eikogram::Postscript::Model::Literals::Number.new(1))
    expect(array[2]).to be_a(Eikogram::Postscript::Model::Operators::Arithmetic::Add)
  end

  it "keeps every literal form inside array literals" do
    program = parse("[ (text) <DEAD> /name {} ] pop\n")

    array = program.body.first
    expect(array[0]).to eq(Eikogram::Postscript::Model::Literals::StringLiteral.new("text"))
    expect(array[1]).to eq(Eikogram::Postscript::Model::Literals::HexLiteral.new("DEAD"))
    expect(array[2]).to eq(Eikogram::Postscript::Model::Literals::Name.new("name",
                                                                           literal: true))
    expect(array[3]).to be_a(Eikogram::Postscript::Model::Literals::Procedure)
  end
end
