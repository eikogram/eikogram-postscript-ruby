# frozen_string_literal: true

require "eikogram/postscript"
require "timeout"

RSpec.describe Eikogram::Postscript::Source::AstBuilder do
  def parse(src)
    Eikogram::Postscript::Source.parse(src)
  end

  let(:ps) { Eikogram::Postscript }

  scopes = {
    "userdict" => ["userdict begin", "end", ""],
    "a dictionary opened conditionally" =>
      ["/P 5 dict def P begin", "end 1 1 eq {P begin} if", "end"],
    "a dictionary opened under stopped" =>
      ["/P 5 dict def P begin", "end {P begin} stopped", "end"],
    "an indexed dictionary" =>
      ["/P 5 dict def P begin", "end P 0 index begin", "end"],
    "a dictionary fetched from an array" =>
      ["/P 5 dict def P begin", "end [P] 0 get begin", "end"],
    "a dictionary copied with forall" =>
      ["/P 5 dict def P begin", "end P {def} forall", ""],
    "a dictionary guarded by known not" =>
      ["userdict /P known not {userdict /P 10 dict put} if P begin",
       "end P begin", "end"],
    "a dictionary guarded by where" =>
      ["/P where {pop} {/P 9 dict def} ifelse P begin", "end P begin", "end"],
    "an existing dictionary protected by prolog guards" =>
      ["/P 9 dict def P begin",
       "end userdict /P known not {userdict /P 10 dict put} if " \
       "/P where {pop} {/P 9 dict def} ifelse P begin", "end"],
    "a readonly dictionary" =>
      ["/P 9 dict dup begin", "end readonly def P begin", "end"],
    "statusdict" => ["statusdict begin", "end statusdict begin", "end"],
    "an immediately evaluated dictionary" =>
      ["/P 9 dict def P begin", "end //P begin", "end"],
    "an externally supplied dictionary" =>
      ["ExternalProlog begin", "end ExternalProlog begin", "end"],
    "a dictionary saved by put" =>
      ["userdict /P 9 dict dup begin", "end put P begin", "end"],
    "a dictionary saved by exch def" =>
      ["9 dict begin", "currentdict end /P exch def P begin", "end"],
    "a dictionary saved by currentdict end def" =>
      ["9 dict begin", "/P currentdict end def P begin", "end"],
    "a dictionary saved by store" =>
      ["/P 9 dict store P begin", "end P begin", "end"],
    "currentdict" => ["currentdict begin", "end", ""],
    "a dictionary opened by get" =>
      ["/P 9 dict def userdict /P get begin", "end P begin", "end"],
    "a dictionary opened with dup def begin" =>
      ["/P 9 dict dup def begin", "end P begin", "end"],
    "a dictionary reopened by a helper" =>
      ["/F 20 dict def F begin", "end /B {F begin} def B", "end"],
  }

  it "parses repeated calls without expanding the entire call tree" do
    source = "/a {#{'1 pop ' * 200}} def /b {#{'a ' * 63}} def " + ("b " * 500)
    ["", "currentfile pop 1 "].each do |prefix|
      program = Timeout.timeout(5) { parse(prefix + source) }
      expect(program.body.grep(ps::Model::InvokeProcedure).size).to eq(500)
    end
  end

  %i[ruby native].each do |engine|
    context "with the #{engine} lexer" do
      before do
        skip "parsanol native engine unavailable" if engine == :native &&
          !ps::Source::NativeEngine.available?
      end

      it "retains ordinary procedures defined in userdict" do
        source = "userdict begin /foo {newpath} def end foo"
        program = ps.parse(source, engine: engine)
        expect(program.body.last).to be_a(ps::Model::InvokeProcedure)
        expect(program.body.last.name).to eq("foo")
      end

      it "retains a scope opened in both branches of a language level check" do
        source = "/P 5 dict def P begin /rectfill {newpath pop pop pop pop} " \
                 "def end /languagelevel where {pop languagelevel} {1} " \
                 "ifelse 2 ge {P begin} {P begin} ifelse " \
                 "0 0 1 1 rectfill end showpage"
        program = ps.parse(source, engine: engine)
        calls = program.body.grep(ps::Model::InvokeProcedure)
        expect(calls.map(&:name)).to eq(["rectfill"])
        violations = ps::Validation::Levels.violations(program, level: 1)
        expect(violations.map(&:keyword)).to eq(["languagelevel"])
      end

      it "keeps globaldict procedures distinct from built-in operators" do
        source = "globaldict begin /rectfill {newpath pop pop pop pop} def " \
                 "/box {0 0 moveto} def end globaldict begin " \
                 "0 0 1 1 rectfill box end showpage"
        program = ps.parse(source, engine: engine)
        calls = program.body.grep(ps::Model::InvokeProcedure)
        expect(calls.map(&:name)).to eq(%w[rectfill box])
        violations = ps::Validation::Levels.violations(program, level: 1)
        expect(violations.map(&:keyword)).not_to include("rectfill")
        report = ps::Capability::Report.call(program, target: :svg)
        expect(report.entries.map(&:keyword)).not_to include("rectfill")
      end

      it "finds global procedures below userdict after end" do
        source = "globaldict begin /box {newpath} def end box " \
                 "/box {closepath} def box"
        program = ps.parse(source, engine: engine)
        calls = program.body.grep(ps::Model::InvokeProcedure)
        expect(calls.map(&:procedure)).to eq(
          program.body.grep(ps::Model::Literals::Procedure),
        )
      end

      scopes.each do |name, (open, reopen, close)|
        it "resolves user procedures defined in #{name}", :aggregate_failures do
          source = "#{open} /rectfill {newpath pop pop pop pop} def " \
                   "/box {0 0 moveto 10 10 lineto stroke} def " \
                   "#{reopen} 0 0 1 1 rectfill box #{close} showpage\n"
          program = ps.parse(source, engine: engine)
          calls = program.body.grep(ps::Model::InvokeProcedure)
          expect(calls.map(&:name)).to include("rectfill")
          expect(calls.last(2).map(&:name)).to eq(%w[rectfill box])
          expect(ps::Validation::Levels.violations(program, level: 1)).to be_empty
          report = ps::Capability::Report.call(program, target: :svg)
          expect(report.entries.map(&:keyword)).not_to include("rectfill")
        end
      end
    end

    it "rejects a stray closing procedure delimiter with the #{engine} lexer" do
      skip "parsanol native engine unavailable" if engine == :native &&
        !Eikogram::Postscript::Source::NativeEngine.available?

      expect { Eikogram::Postscript.parse("%!PS\n}\n", engine: engine) }
        .to raise_error(Eikogram::Postscript::SyntaxError, "unbalanced procedure braces") { |error|
          expect(error.source_position).to eq([2, 1])
        }
    end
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
       ["%%Custom: repeated", 4], ["%%Custom: repeated", 7],
       ["%%EOF", program.body.size]],
    )
    expect(program.body.values_at(3, 4, 7).map(&:text))
      .to eq(["EndResource", "Custom: repeated", "Custom: repeated"])
    expect(program.body[6]).to be_a(Eikogram::Postscript::Model::Operators::Font::Findfont)
    expect(program.body.size).to eq(9)
  end

  it "assigns nested composite comments to their top-level composite's index" do
    program = parse(composite_source)
    expect(program.dsc_comments.map { |c| [c.text, c.body_index] }).to eq(
      [["%%Before", 1], ["%%Procedure", 2], ["%%Array", 2],
       ["%%Dictionary", 2], ["%%ProcedureEnd", 2], ["%%After", 3]],
    )
    expect(program.body[2]).to be_a(Eikogram::Postscript::Model::Literals::Procedure)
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
    expect(program.header.custom).to be_empty
    expect(program.body.grep(Eikogram::Postscript::Model::Program::Section).map(&:keyword))
      .to eq(["Trailer"])
  end

  it "leaves (atend) header fields unset when no trailer value follows" do
    program = parse("%%BoundingBox: (atend)\n%%Pages: (atend)\n")
    expect(program.header.bounding_box).to be_nil
    expect(program.header.page_count).to be_nil
    expect(program.header.custom).to be_empty
  end

  context "with deferred fields and nested documents" do
    let(:source) do
      <<~PS
        %%BoundingBox: (atend)
        %%HiResBoundingBox: (atend)
        %%Pages: (atend)
        %%EndComments
        %%BeginDocument: inset.eps
        %%BoundingBox: 0 0 20 20
        %%BeginDocument: nested.eps
        %%Trailer
        %%Pages: 8
        %%EndDocument
        %%Trailer
        %%HiResBoundingBox: 0 0 19.5 20
        %%EOF
        %%EndDocument
        %%PageTrailer
        %%Pages: 9
        showpage
      PS
    end

    it "resolves deferred fields only after the outer document's Trailer" do
      program = parse(source + <<~PS)
        %%Trailer
        %%BoundingBox: 0 0 100 200
        %%HiResBoundingBox: 0 0 99.5 200
        %%Pages: 2 1
        %%EOF
      PS

      expect(program.header.to_h).to include(
        bounding_box: [0, 0, 100, 200], hires_bounding_box: [0, 0, 99.5, 200],
        page_count: 2, pages: 1
      )
    end

    it "ignores body values when the outer trailer is missing" do
      expect(parse(source).header.to_h).to include(
        bounding_box: nil, hires_bounding_box: nil, page_count: nil,
      )
    end

    it "keeps embedded values out of a header without EndComments" do
      program = parse(source.sub("%%EndComments\n", ""))
      expect(program.header.bounding_box).to be_nil
      expect(program.header.page_count).to be_nil
    end
  end

  it "captures HiResBoundingBox when present" do
    program = parse("%%HiResBoundingBox: 0.0 0.0 99.5 99.5\n")
    expect(program.header.hires_bounding_box).to eq([0.0, 0.0, 99.5, 99.5])
  end

  context "with DSC pages and sections" do
    let(:source) do
      <<~PS
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 200 150
        %%Title: DSC example
        %%Pages: 2
        %%DocumentFonts: Helvetica
        %%+ Times-Roman Courier
        %%DocumentNeededResources: font Helvetica
        %%+ procset Example 1.0 0
        %%DocumentProcessColors: Cyan Magenta
        %%+ Yellow Black
        %%DocumentCustomColors: (Spot Red)
        %%+ (Spot Blue)
        %%Vendor: first: value
        %%+ more detail
        %%Vendor: second value
        %%Flag
        %%Empty:
        %%EndComments
        %%BeginProlog
        /unit { 1 } def
        %%EndProlog
        %%BeginSetup
        1 setlinewidth
        %%EndSetup
        %%Page: (First page) 1
        showpage
        %%Page: second 2
        showpage
        %%Trailer
        %%EOF
      PS
    end
    let(:program) { parse(source) }

    it "captures the typed header and continued resource lists" do
      expect(program.header.to_h).to include(
        bounding_box: [0.0, 0.0, 200.0, 150.0], title: "DSC example",
        page_count: 2, pages: nil,
        document_fonts: %w[Helvetica Times-Roman Courier],
        document_needed_resources: [%w[font Helvetica], %w[procset Example 1.0 0]],
        document_process_colors: %w[Cyan Magenta Yellow Black],
        document_custom_colors: ["(Spot Red)", "(Spot Blue)"]
      )
    end

    it "keeps unknown comment values and duplicates in order alongside custom" do
      expect(program.header.comments).to eq([
                                              ["Vendor", "first: value\nmore detail"], ["Vendor", "second value"],
                                              ["Flag", nil], ["Empty", ""]
                                            ])
      expect(program.header.custom).to eq(
        "Vendor: first: value" => true, "+ more detail" => true,
        "Vendor: second value" => true, "Flag" => true, "Empty:" => true
      )
    end

    it "records typed sections and pages among the executable statements" do
      markers = program.body.grep(Eikogram::Postscript::Model::Program::DSCMarker)
      expect(markers.map(&:keyword)).to eq(%w[
                                             BeginProlog EndProlog BeginSetup EndSetup Page Page Trailer
                                           ])
      expect(markers.grep(Eikogram::Postscript::Model::Program::Section).length).to eq(5)
      expect(markers.grep(Eikogram::Postscript::Model::Program::Page).map do |page|
        [page.label, page.ordinal]
      end).to eq([["(First page)", 1], ["second", 2]])
      expect(program.body[4].keyword).to eq("EndProlog")
      expect(program.body.last.keyword).to eq("Trailer")
    end

    it "retains the new fields when copying a header" do
      copy = program.header.with(title: "Changed")
      expect(copy.to_h).to eq(program.header.to_h.merge(title: "Changed"))
      expect(copy.comments).to be_frozen
      expect(copy.comments.first).to be_frozen
      expect(copy.document_fonts).to be_frozen
    end
  end

  it "keeps quoted and nested resource names together" do
    header = parse("%%DocumentCustomColors: (Spot (Red)) (Spot Blue)\n").header
    expect(header.document_custom_colors).to eq(["(Spot (Red))", "(Spot Blue)"])
  end

  it "does not continue a resource list across code or section boundaries" do
    program = parse("%%DocumentFonts: Helvetica\n0 pop\n%%+ orphan\n" \
                    "%%BeginSetup\n%%+ another\n")
    expect(program.header.document_fonts).to eq(["Helvetica"])
    expect(program.header.comments).to be_empty
    markers = program.body.grep(Eikogram::Postscript::Model::Program::DSCMarker)
    expect(markers.map(&:text)).to eq(["+ orphan", "BeginSetup\n%%+ another"])
  end

  it "builds Moveto from operands" do
    program = parse("10 20 moveto\n")
    op = program.body.last
    expect(op).to be_a(Eikogram::Postscript::Model::Operators::Path::Moveto)
    expect(op.x).to eq(10)
    expect(op.y).to eq(20)
  end

  it "reports an overflowing real used as an index as a syntax error" do
    expect { parse("1e999 index") }.to raise_error(Eikogram::Postscript::SyntaxError)
  end

  [
    "1e400",
    "-1e400",
    "1e99999 pop",
    "-1e999",
    "[1e999] pop",
    "{ 1e999 } pop",
    "<< /a 1e999 >> pop",
    "%%BoundingBox: 0 0 1e999 1",
    "%%HiResBoundingBox: (atend)\n%%Trailer\n%%HiResBoundingBox: 0 0 1 -1e999",
  ].each do |source|
    it "rejects numeric overflow while parsing #{source.inspect}" do
      expect { parse(source) }
        .to raise_error(Eikogram::Postscript::SyntaxError, "numeric operand out of range")
    end
  end

  it "reports an integer outside the operand float range inside a procedure" do
    expect { parse("{ #{'9' * 400} 1 roll }") }.to raise_error(Eikogram::Postscript::SyntaxError)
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

  {
    "[1 0 0 1\n%%Page: 1 1\n10 20] concat" => [1, 0, 0, 1, 10, 20],
    "[3\n%%BeginSetup\n5] 0 setdash" => [3, 5],
  }.each do |source, values|
    it "keeps DSC markers out of #{source.lines.last.strip} operands" do
      body = parse(source).body
      array = body.grep(Eikogram::Postscript::Model::Literals::ArrayLiteral).first
      expect(array.elements.map(&:value)).to eq(values)
      expect(body.grep(Eikogram::Postscript::Model::Program::DSCMarker).size).to eq(1)
    end
  end

  ["<< /a \n%%Page: 1 1\n1 /b 2 >>",
   "<< /a 1\n%%Page: 1 1\n/b 2 >>"].each do |source|
    it "keeps dictionary values and the marker in #{source.inspect}" do
      body = parse(source).body
      dict = body.grep(Eikogram::Postscript::Model::Literals::Dictionary).first
      expect(dict.entries.transform_values(&:value)).to eq("a" => 1, "b" => 2)
      expect(body.grep(Eikogram::Postscript::Model::Program::Page).map(&:ordinal)).to eq([1])
    end
  end
end
