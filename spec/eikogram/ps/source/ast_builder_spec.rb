# frozen_string_literal: true

require "eikogram/ps"

RSpec.describe Eikogram::Ps::Source::AstBuilder do
  def parse(src)
    Eikogram::Ps::Source.parse(src)
  end

  arrays_with_marks = [
    "[ mark 1 2 ]",
    "[ mark 1 2 ] pop pop",
    "[ 1 mark exch pop ]",
    "[ mark /x pop pop ]",
    "[ mark dup pop pop 1 ]",
    "[ 1 mark 2 3 counttomark array astore exch pop ]",
    "[ mark 1 2 counttomark {pop} repeat pop 3 ]",
    "[ mark 1 { cleartomark } exec 2 ]",
    "[ mark /x 1 >> ]",
  ]
  plain_marks = [
    "[ 1 2",
    "[ 1 2 3 counttomark array astore",
    "[ 1 2 counttomark {pop} repeat pop",
    "[",
    "[ pop",
    "[ /a 1 >>",
    "[ /Title (x) /DOCINFO /pdfmark load exec",
    "[ /X 1 /DOCINFO {pdfmark} exec",
    "/pm {pdfmark} def [ /Title (x) /DOCINFO pm",
  ]
  procedures_with_marks = [
    "/m { 1 [ } def",
    "/m { /x [ } def m pop",
    "true { (a) [ } if",
  ]
  arrays_with_inner_marks = [
    "[ [ 1 pop pop 2 ]",
    "[ [ [1] pop pop 2 ]",
    "[ [ 1 2 add pop pop 3 ]",
    "[ [ 2 dup mul neg pop pop 3 ]",
    "[ [ mark 1 2 sub pop pop pop 3 ]",
    "[ [ mark 1 pop pop /x 1 >> 2 ]",
    "[ [ 1 { ] } exec ]",
    "[ [ 1 true { ] } if ]",
    "[ [ /T (x) /DOCINFO /pdfmark load exec 2 ]",
  ]

  trailing_comments = %w[EOF Trailer]

  let(:two_page_source) do
    <<~PS
      %!PS-Adobe-3.0
      %%Pages: 2
      %%EndComments
      [ /Title (D) /DOCINFO pdfmark
      %%Page: 1 1
      0 0 moveto 9 9 lineto stroke showpage
      %%Page: 2 2
      [ matrix currentmatrix ] pop showpage
      %%EOF
    PS
  end

  %i[ruby native].each do |engine|
    context "with the #{engine} lexer" do
      before do
        skip "parsanol native engine unavailable" if engine == :native &&
          !Eikogram::Ps::Source::NativeEngine.available?
      end

      it "keeps the mark and pdfmark arguments in source order" do
        program = Eikogram::Ps.parse("%!PS\n[ /Title (Doc) /DOCINFO pdfmark\nshowpage\n",
                                     engine: engine)
        expect(program.body.grep(Eikogram::Ps::Model::UnknownOperator).map(&:keyword))
          .to eq(["[", "pdfmark"])
        expect(program.body[1..3]).to match(
          [have_attributes(value: "Title", literal: true),
           have_attributes(value: "Doc"),
           have_attributes(value: "DOCINFO", literal: true)],
        )
        expect(program.body.last.keyword).to eq("showpage")
      end

      it "keeps a mark cleared by cleartomark" do
        program = Eikogram::Ps.parse("[ 1 2 cleartomark", engine: engine)
        expect(program.body.values_at(0, 3).map(&:keyword)).to eq(["[", "cleartomark"])
      end

      it "keeps the array assigned by def separate from an earlier pdfmark" do
        source = "[ /Title (D) /DOCINFO pdfmark /m [ matrix currentmatrix ] def showpage"
        body = Eikogram::Ps.parse(source, engine: engine).body
        expect(body.grep(Eikogram::Ps::Model::UnknownOperator).map(&:keyword))
          .to eq(["[", "pdfmark"])
        expect(body[6].elements.map(&:keyword)).to eq(%w[matrix currentmatrix])
        expect(body[7]).to have_attributes(keyword: "def", key: body[5], value: body[6])
        expect(body.last.keyword).to eq("showpage")
      end

      it "keeps computed arrays on either side of cleartomark intact" do
        source = "[ [ 1 2 add ] cleartomark [ currentrgbcolor ] pop"
        body = Eikogram::Ps.parse(source, engine: engine).body
        expect(body.values_at(0, 2, 4).map(&:keyword)).to eq(["[", "cleartomark", "pop"])
        expect(body[1].elements.last.keyword).to eq("add")
        expect(body[3].elements.map(&:keyword)).to eq(["currentrgbcolor"])
      end

      it "keeps an array that uses pop as a pdfmark argument" do
        source = "[ /Rect [ 0 0 10 20 dup pop ] /ANN pdfmark"
        body = Eikogram::Ps.parse(source, engine: engine).body
        expect(body.first).to have_attributes(keyword: "[")
        expect(body[2].elements.last(2).map(&:keyword)).to eq(%w[dup pop])
        expect(body.last.keyword).to eq("pdfmark")
      end

      it "preserves page boundaries between pdfmark and a computed array" do
        program = Eikogram::Ps.parse(two_page_source, engine: engine)
        expect(program.body.grep(Eikogram::Ps::Model::Operator).map(&:keyword))
          .to eq(["[", "pdfmark", "moveto", "lineto", "stroke", "showpage", "pop", "showpage"])
        output = Eikogram::Ps.serialize(program)
        expect(output.lines.map(&:chomp).grep(/^(?:pdfmark|%%Page:|showpage)/))
          .to eq(["pdfmark", "%%Page: 1 1", "showpage", "%%Page: 2 2", "showpage"])
      end

      arrays_with_marks.each do |source|
        it "preserves the bracketed array in #{source}" do
          program = Eikogram::Ps.parse("%!PS\n#{source}\n", engine: engine)
          array = program.body.first
          expect(array).to be_a(Eikogram::Ps::Model::Literals::ArrayLiteral)
          expect(array.elements).to include(have_attributes(keyword: "mark"))
          expect(program.body.drop(1).map(&:keyword)).to eq(source.partition("]").last.split)
        end
      end

      plain_marks.each do |source|
        it "preserves the plain mark in #{source}" do
          program = Eikogram::Ps.parse("%!PS\n#{source}\n", engine: engine)
          expect(program.body.grep(Eikogram::Ps::Model::UnknownOperator).map(&:keyword))
            .to include("[")
        end
      end

      procedures_with_marks.each do |source|
        it "keeps the mark after a procedure operand in #{source}" do
          program = Eikogram::Ps.parse(source, engine: engine)
          procedure = program.body.grep(Eikogram::Ps::Model::Literals::Procedure).fetch(0)
          expect(procedure.body.last).to be_a(Eikogram::Ps::Model::UnknownOperator)
          expect(procedure.body.last.keyword).to eq("[")
        end
      end

      trailing_comments.each do |comment|
        it "keeps a plain mark before %%#{comment}" do
          program = Eikogram::Ps.parse("%!PS\n[\n%%#{comment}\n", engine: engine)
          expect(program.body.first).to be_a(Eikogram::Ps::Model::UnknownOperator)
          expect(program.body.first.keyword).to eq("[")
          expect(program.dsc_comments.map(&:text)).to include("%%#{comment}")
        end
      end

      arrays_with_inner_marks.each do |source|
        it "pairs the outer brackets when code consumes the inner mark in #{source}" do
          program = Eikogram::Ps.parse(source, engine: engine)
          expect(program.body.size).to eq(1)
          array = program.body.first
          expect(array).to be_a(Eikogram::Ps::Model::Literals::ArrayLiteral)
          expect(array.first).to be_a(Eikogram::Ps::Model::UnknownOperator)
          expect(array.first.keyword).to eq("[")
        end
      end

      it "closes the array after pop removes an explicit mark" do
        program = Eikogram::Ps.parse("[ 1 mark pop 2 ]", engine: engine)
        expect(program.body.fetch(0).elements).to match(
          [have_attributes(value: 1), have_attributes(keyword: "mark"),
           have_attributes(keyword: "pop"), have_attributes(value: 2)],
        )
      end

      it "keeps one array when consecutive pops remove nested marks" do
        program = Eikogram::Ps.parse("[ 1 mark mark pop pop 2 ]", engine: engine)
        expect(program.body.size).to eq(1)
        elements = program.body.first.elements
        expect(elements.values_at(0, 5).map(&:value)).to eq([1, 2])
        expect(elements[1..4].map(&:keyword)).to eq(%w[mark mark pop pop])
      end

      it "keeps the mark when consecutive pops remove only its operands" do
        source = "[ mark 1 2 pop pop cleartomark 3 ]"
        program = Eikogram::Ps.parse(source, engine: engine)
        array = program.body.fetch(0)
        expect(array.elements.values_at(0, 5).map(&:keyword)).to eq(%w[mark cleartomark])
        expect(array[6].value).to eq(3)
      end

      it "keeps the outer array when pop removes an operand before a plain mark" do
        body = Eikogram::Ps.parse("[ 1 pop [ 2 cleartomark 3 ]", engine: engine).body
        expect(body.size).to eq(1)
        expect(body.first.elements).to match(
          [have_attributes(value: 1), have_attributes(keyword: "pop"),
           have_attributes(keyword: "["), have_attributes(value: 2),
           have_attributes(keyword: "cleartomark"), have_attributes(value: 3)],
        )
      end

      it "keeps a pop of an ordinary operand inside its own array" do
        body = Eikogram::Ps.parse("[ [ 1 pop 2 ]", engine: engine).body
        expect(body.first).to have_attributes(keyword: "[")
        expect(body.last.elements).to match(
          [have_attributes(value: 1), have_attributes(keyword: "pop"), have_attributes(value: 2)],
        )
      end

      it "keeps the inner array when only the computed value is popped" do
        body = Eikogram::Ps.parse("[ [ 1 2 add pop 3 ]", engine: engine).body
        expect(body.first).to have_attributes(keyword: "[")
        expect(body.last.elements).to match(
          [have_attributes(value: 1), have_attributes(value: 2), have_attributes(keyword: "add"),
           have_attributes(keyword: "pop"), have_attributes(value: 3)],
        )
      end

      it "does not infer a popped mark from an operator without declared arity" do
        source = "0 0 moveto [ [ currentpoint pop ]"
        body = Eikogram::Ps.parse(source, engine: engine).body
        expect(body[-2]).to have_attributes(keyword: "[")
        expect(body.last.elements.map(&:keyword)).to eq(%w[currentpoint pop])
      end

      it "keeps nested array boundaries when cleartomark removes an explicit mark" do
        source = "[ [ mark 1 2 cleartomark 3 ] 4 ]"
        program = Eikogram::Ps.parse(source, engine: engine)
        expect(program.body.size).to eq(1)
        outer = program.body.first
        expect(outer[0].elements.first.keyword).to eq("mark")
        expect(outer[1].value).to eq(4)
      end

      it "closes the inner mark in either branch and the outer array after ifelse" do
        source = "[ [ 1 true { 2 ] } { ] } ifelse pop 3 ]"
        program = Eikogram::Ps.parse(source, engine: engine)
        expect(program.body.size).to eq(1)
        elements = program.body.first.elements
        expect(elements.first.keyword).to eq("[")
        expect(elements.values_at(3, 4).map { |branch| branch.body.last.keyword })
          .to eq(["]", "]"])
        expect(elements.values_at(5, 6).map(&:keyword)).to eq(%w[ifelse pop])
        expect(elements.last.value).to eq(3)
      end

      it "pairs the surrounding array across a mark and a procedure" do
        program = Eikogram::Ps.parse("[ [ [1] cleartomark { ] } 2 ]", engine: engine)
        array = program.body.fetch(0)
        expect(array[0].keyword).to eq("[")
        expect(array[1].elements.map(&:value)).to eq([1])
        expect(array[3].body.first.keyword).to eq("]")
        expect(array[4].value).to eq(2)
      end

      it "keeps the closing operators inside both branches" do
        program = Eikogram::Ps.parse("[ 1 true { 2 ] } { ] } ifelse pop", engine: engine)
        expect(program.body.first.keyword).to eq("[")
        expect(program.body.values_at(3, 4).map { |proc| proc.body.last.keyword })
          .to eq(["]", "]"])
        expect(program.body.last.keyword).to eq("pop")
      end

      it "keeps a dictionary made with a mark inside the closing branch" do
        source = "[ true { [ /x 1 >> ] } { ] } ifelse pop"
        body = Eikogram::Ps.parse(source, engine: engine).body
        expect(body.values_at(0, 1, 4, 5).map(&:keyword)).to eq(["[", "true", "ifelse", "pop"])
        expect(body[2].body).to match(
          [have_attributes(keyword: "["), have_attributes(value: "x"),
           have_attributes(value: 1), have_attributes(keyword: ">>"), have_attributes(keyword: "]")],
        )
        expect(body[3].body.map(&:keyword)).to eq(["]"])
      end

      it "keeps a procedure's dictionary closer separate from an enclosing dictionary" do
        source = "<< /p { [ /x 1 >> } /y 2 >>"
        dictionary = Eikogram::Ps.parse(source, engine: engine).body.fetch(0)
        expect(dictionary["p"].body.last.keyword).to eq(">>")
        expect(dictionary["y"].value).to eq(2)
      end
    end

    it "rejects a stray closing procedure delimiter with the #{engine} lexer" do
      skip "parsanol native engine unavailable" if engine == :native &&
        !Eikogram::Ps::Source::NativeEngine.available?

      expect { Eikogram::Ps.parse("%!PS\n}\n", engine: engine) }
        .to raise_error(Eikogram::Ps::SyntaxError, "unbalanced procedure braces") { |error|
          expect(error.source_position).to eq([2, 1])
        }
    end
  end

  {
    "{ { 1 }" => [3, "unbalanced procedure braces"],
    "[ [1]" => [3, "unbalanced array_close"],
    "<< /key << /nested 1 >>" => [3, "unbalanced dict_close"],
  }.each do |source, (column, message)|
    it "positions #{message} at the opening token during grammar validation" do
      expect { Eikogram::Ps::Source.parse("% heading\n  #{source}", strict_arrays: true) }
        .to raise_error(Eikogram::Ps::SyntaxError, message) { |error|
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
    tokens = Eikogram::Ps::Source::Lexer.tokenize("{1}[2]<<>>name\n{3}[4]<<>>name")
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
    expect(program.body[6]).to be_a(Eikogram::Ps::Model::Operators::Font::Findfont)
    expect(program.body.size).to eq(9)
  end

  it "assigns nested composite comments to their top-level composite's index" do
    program = parse(composite_source)
    expect(program.dsc_comments.map { |c| [c.text, c.body_index] }).to eq(
      [["%%Before", 1], ["%%Procedure", 2], ["%%Array", 2],
       ["%%Dictionary", 2], ["%%ProcedureEnd", 2], ["%%After", 3]],
    )
    expect(program.body[2]).to be_a(Eikogram::Ps::Model::Literals::Procedure)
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
    expect(program.body.grep(Eikogram::Ps::Model::Program::Section).map(&:keyword))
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
      markers = program.body.grep(Eikogram::Ps::Model::Program::DSCMarker)
      expect(markers.map(&:keyword)).to eq(%w[
                                             BeginProlog EndProlog BeginSetup EndSetup Page Page Trailer
                                           ])
      expect(markers.grep(Eikogram::Ps::Model::Program::Section).length).to eq(5)
      expect(markers.grep(Eikogram::Ps::Model::Program::Page).map do |page|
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
    markers = program.body.grep(Eikogram::Ps::Model::Program::DSCMarker)
    expect(markers.map(&:text)).to eq(["+ orphan", "BeginSetup\n%%+ another"])
  end

  it "builds Moveto from operands" do
    program = parse("10 20 moveto\n")
    op = program.body.last
    expect(op).to be_a(Eikogram::Ps::Model::Operators::Path::Moveto)
    expect(op.x).to eq(10)
    expect(op.y).to eq(20)
  end

  it "reports an overflowing real used as an index as a syntax error" do
    expect { parse("1e999 index") }.to raise_error(Eikogram::Ps::SyntaxError)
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
        .to raise_error(Eikogram::Ps::SyntaxError, "numeric operand out of range")
    end
  end

  it "reports an integer outside the operand float range inside a procedure" do
    expect { parse("{ #{'9' * 400} 1 roll }") }.to raise_error(Eikogram::Ps::SyntaxError)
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
    expect(proc).to be_a(Eikogram::Ps::Model::Literals::Procedure)
    # Procedure body has Number, Number, Moveto in source order.
    expect(proc.body.length).to eq(3)
    expect(proc.body.last).to be_a(Eikogram::Ps::Model::Operators::Path::Moveto)
  end

  it "captures InvokeProcedure when def'd name is invoked" do
    program = parse("/foo { 10 10 moveto } def\nfoo\n")
    inv = program.body.last
    expect(inv).to be_a(Eikogram::Ps::Model::InvokeProcedure)
    expect(inv.name).to eq("foo")
  end

  it "preserves unknown operators" do
    program = parse("nonsense_operator\n")
    op = program.body.first
    expect(op).to be_a(Eikogram::Ps::Model::UnknownOperator)
    expect(op.keyword).to eq("nonsense_operator")
  end

  it "keeps a dictionary literal in the program body" do
    program = parse("<< /PageSize [612 792] >> setpagedevice\n")

    dict = program.body.first
    expect(dict).to be_a(Eikogram::Ps::Model::Literals::Dictionary)
    expect(dict["PageSize"]).to eq(Eikogram::Ps::Model::Literals::ArrayLiteral.new([
                                                                                     Eikogram::Ps::Model::Literals::Number.new(612),
                                                                                     Eikogram::Ps::Model::Literals::Number.new(792),
                                                                                   ]))
    expect(program.body.last.keyword).to eq("setpagedevice")
  end

  it "keeps procedures inside dictionary entries" do
    program = parse("/d << /p { 1 2 add } >> def\n")

    dict = program.body[1]
    expect(dict).to be_a(Eikogram::Ps::Model::Literals::Dictionary)
    expect(dict["p"]).to be_a(Eikogram::Ps::Model::Literals::Procedure)
    expect(program.body.last).to be_a(Eikogram::Ps::Model::Operators::Dictionary::Def)
  end

  it "keeps operators inside array literals" do
    program = parse("[ 1 2 add ] pop\n")

    array = program.body.first
    expect(array).to be_a(Eikogram::Ps::Model::Literals::ArrayLiteral)
    expect(array.length).to eq(3)
    expect(array[0]).to eq(Eikogram::Ps::Model::Literals::Number.new(1))
    expect(array[2]).to be_a(Eikogram::Ps::Model::Operators::Arithmetic::Add)
  end

  it "keeps every literal form inside array literals" do
    program = parse("[ (text) <DEAD> /name {} ] pop\n")

    array = program.body.first
    expect(array[0]).to eq(Eikogram::Ps::Model::Literals::StringLiteral.new("text"))
    expect(array[1]).to eq(Eikogram::Ps::Model::Literals::HexLiteral.new("DEAD"))
    expect(array[2]).to eq(Eikogram::Ps::Model::Literals::Name.new("name",
                                                                   literal: true))
    expect(array[3]).to be_a(Eikogram::Ps::Model::Literals::Procedure)
  end

  {
    "[1 0 0 1\n%%Page: 1 1\n10 20] concat" => [1, 0, 0, 1, 10, 20],
    "[3\n%%BeginSetup\n5] 0 setdash" => [3, 5],
  }.each do |source, values|
    it "keeps DSC markers out of #{source.lines.last.strip} operands" do
      body = parse(source).body
      array = body.grep(Eikogram::Ps::Model::Literals::ArrayLiteral).first
      expect(array.elements.map(&:value)).to eq(values)
      expect(body.grep(Eikogram::Ps::Model::Program::DSCMarker).size).to eq(1)
    end
  end

  ["<< /a \n%%Page: 1 1\n1 /b 2 >>",
   "<< /a 1\n%%Page: 1 1\n/b 2 >>"].each do |source|
    it "keeps dictionary values and the marker in #{source.inspect}" do
      body = parse(source).body
      dict = body.grep(Eikogram::Ps::Model::Literals::Dictionary).first
      expect(dict.entries.transform_values(&:value)).to eq("a" => 1, "b" => 2)
      expect(body.grep(Eikogram::Ps::Model::Program::Page).map(&:ordinal)).to eq([1])
    end
  end
end
