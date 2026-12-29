# frozen_string_literal: true

require "spec_helper"

# Round-trip property: for any PS source the parser accepts,
# serializing the parsed program and re-parsing yields an
# equivalent program (modulo formatting normalization).
#
# Catches: serializer missing operands, parser losing information,
# serializer re-emitting in a non-canonical form. It describes parse
# and serialize together, not one class.
# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "postscript round-trip property" do
  fixtures = [
    "simple square (path + fill)",
    "color operators (rgb / gray / cmyk / hsb)",
    "graphics state (gsave / grestore / setlinewidth / setdash)",
    "transformations (translate / scale / rotate)",
    "procedures (/foo { ... } def foo)",
    "text operators (findfont / scalefont / setfont / show)",
  ].zip(
    [
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        newpath
        10 10 moveto
        90 10 lineto
        90 90 lineto
        10 90 lineto
        closepath
        fill
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        1 0 0 setrgbcolor
        0.5 setgray
        0.1 0.2 0.3 0.4 setcmykcolor
        0.7 0.5 0.3 sethsbcolor
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        gsave
        2 setlinewidth
        [5 3] 1 setdash
        newpath 10 10 moveto 90 90 lineto stroke
        grestore
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        gsave
        10 20 translate
        2 3 scale
        45 rotate
        newpath 0 0 moveto 10 0 lineto 10 10 lineto closepath fill
        grestore
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        /sq { newpath 0 0 moveto 10 0 lineto 10 10 lineto closepath fill } def
        sq
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        /Helvetica findfont 12 scalefont setfont
        10 50 moveto (Hello) show
        showpage
      PS
    ],
  )

  fixtures.each do |description, source|
    it "round-trips #{description}" do
      program1 = Eikogram::Postscript.parse(source)
      ps1 = Eikogram::Postscript.serialize(program1)
      program2 = Eikogram::Postscript.parse(ps1)
      ps2 = Eikogram::Postscript.serialize(program2)
      # Idempotent after the first round-trip.
      expect(ps2).to eq(ps1)
      # And both have a valid header.
      expect(ps1).to start_with("%!PS-Adobe-")
      expect(ps1).to include("%%EndComments")
      expect(ps1).to include("showpage")
    end
  end

  {
    "]" => "mark 1 2 counttomark ] pop",
    ">>" => "1 >> 2",
    "}" => "}",
  }.each do |closer, source|
    it "preserves a stray #{closer} as an operator in source order" do
      program = Eikogram::Postscript.parse(source)
      words = source.split
      operator = program.body.fetch(words.index(closer))
      expect(operator).to be_a(Eikogram::Postscript::Model::UnknownOperator)
      expect(operator.keyword).to eq(closer)
      serialized = Eikogram::Postscript.serialize(program)
      expect(serialized).to include(words.join("\n"))
    end
  end

  it "preserves BoundingBox across round-trip" do
    src = "%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 200 150\nshowpage\n"
    program = Eikogram::Postscript.parse(src)
    expect(program.header.bounding_box).to eq([0.0, 0.0, 200.0, 150.0])
    serialized = Eikogram::Postscript.serialize(program)
    reprogram = Eikogram::Postscript.parse(serialized)
    expect(reprogram.header.bounding_box).to eq([0.0, 0.0, 200.0, 150.0])
  end

  it "preserves HiResBoundingBox across round-trip" do
    src = "%!PS-Adobe-3.0\n%%HiResBoundingBox: 0.0 0.0 99.5 49.5\nshowpage\n"
    program = Eikogram::Postscript.parse(src)
    expect(program.header.hires_bounding_box).to eq([0.0, 0.0, 99.5, 49.5])
    serialized = Eikogram::Postscript.serialize(program)
    reprogram = Eikogram::Postscript.parse(serialized)
    expect(reprogram.header.hires_bounding_box).to eq([0.0, 0.0, 99.5, 49.5])
  end

  it "preserves eps: flag across round-trip when eps: true" do
    src = "%!PS-Adobe-3.0\nshowpage\n"
    program = Eikogram::Postscript.parse(src)
    serialized_eps = Eikogram::Postscript.serialize(program, eps: true)
    expect(serialized_eps).to include("%!PS-Adobe-3.0 EPSF-3.0")
  end

  it "round-trips dictionaries and arrays holding operators" do
    src = <<~PS
      << /PageSize [612 792] >> pop
      /d << /p { 1 2 add } >> def
      [ 1 2 add ] pop
    PS
    program1 = Eikogram::Postscript.parse(src)
    ps1 = Eikogram::Postscript.serialize(program1)
    program2 = Eikogram::Postscript.parse(ps1)
    expect(Eikogram::Postscript.serialize(program2)).to eq(ps1)
  end

  [
    "%%Flag\n%%+ x\n",
    "%%Flag\n%%+ x\n%%+ y\n%%Flag: \n%%+ z\n",
    "%%Flag: \n%%+ x\n%%Flag\n%%+ y\n%%+ z\n",
  ].each do |comments|
    it "round-trips colon-less DSC continuations in #{comments.inspect}" do
      source = "%%Creator: Example\n%%LanguageLevel: 3\n" \
               "#{comments}%%EndComments\nshowpage\n"
      program = Eikogram::Postscript.parse(source)
      serialized = Eikogram::Postscript.serialize(program)
      reparsed = Eikogram::Postscript.parse(serialized)

      expect(serialized).to include(comments)
      expect(reparsed.header.custom).to eq(program.header.custom)
      expect(reparsed.header.to_h).to eq(program.header.to_h)
      expect(Eikogram::Postscript.serialize(reparsed)).to eq(serialized)
    end
  end

  it "keeps needed resources grouped by type when serialized" do
    source = <<~PS
      %%DocumentNeededResources: font Helvetica Times-Roman
      %%+ procset Adobe_CoolType_Core 2.31 0
      %%EndComments
      showpage
    PS
    output = Eikogram::Postscript.serialize(Eikogram::Postscript.parse(source))
    resources = [
      %w[font Helvetica], %w[font Times-Roman],
      %w[procset Adobe_CoolType_Core 2.31 0]
    ]

    expect(output).to include(source)
    expect(Eikogram::Postscript.parse(output).header.document_needed_resources)
      .to eq(resources)
  end

  {
    "DocumentFonts" => [:document_fonts, ""],
    "DocumentNeededResources" => [:document_needed_resources, "font "],
  }.each do |keyword, (field, type)|
    it "wraps #{keyword} within the DSC line limit" do
      fonts = ["F" * 240, *(1..30).map { |i| "Font#{i}-BoldItalic" }]
      source = "%%#{keyword}:\n%%+ #{type}#{fonts.join("\n%%+ #{type}")}\n"
      program = Eikogram::Postscript.parse(source)
      output = Eikogram::Postscript.serialize(program)
      reparsed = Eikogram::Postscript.parse(output)

      expect(output.lines.map { |line| line.chomp.bytesize }.max).to be <= 255
      expect(reparsed.header.public_send(field))
        .to eq(program.header.public_send(field))
    end
  end

  it "keeps continuations attached to typed text comments" do
    title = "%%Title: foo\n%%+ bar\n"
    creator = "%%Creator: Writer\n%%+ Team\n"
    date = "%%CreationDate: 2026-12-11\n%%+ UTC\n"
    source = "#{title}#{creator}#{date}%%Vendor: x\n%%EndComments\nshowpage\n"
    program = Eikogram::Postscript.parse(source)
    output = Eikogram::Postscript.serialize(program)
    header = Eikogram::Postscript.parse(output).header

    expect(output).to include(title, creator, date,
                              "%%Vendor: x\n%%EndComments")
    expect(output).not_to include("\n\n")
    expect(header.to_h).to include(title: "foo\nbar", creator: "Writer\nTeam",
                                   creation_date: "2026-12-11\nUTC")
    expect(program.header.comments).to eq([["Vendor", "x"]])
  end

  {
    "page and resource markers" => <<~PS,
      %%Page: 1 1
      %%+ extra
      %%BeginResource: procset X 1 0
      %%+ more
      %%EndResource
      showpage
    PS
    "an unknown comment" => <<~PS,
      %%Foo:  body value
      %%+  extra
      showpage
    PS
  }.each do |description, body|
    it "keeps continuations with #{description} in the body" do
      source = "%!PS-Adobe-3.0\n%%EndComments\n#{body}"
      program = Eikogram::Postscript.parse(source)
      output = Eikogram::Postscript.serialize(program)
      header, output_body = output.split("%%EndComments\n", 2)
      markers = program.body.grep(Eikogram::Postscript::Model::Program::DSCMarker)

      header_comments = [
        "%%Creator: #{Eikogram::Postscript::Serializer::DEFAULT_CREATOR}\n",
        "%%LanguageLevel: 3\n",
      ]
      expect(header.lines.grep(/^%%/)).to eq(header_comments)
      expect(output_body).to eq("#{body}%%EOF\n")
      expect(markers.map(&:text)).to include(
        body.lines.first(2).join.delete_prefix("%%").chomp,
      )
    end
  end

  it "closes a header-only document with EOF after showpage" do
    source = "%!PS-Adobe-3.0\n%%Title: x\n%%EOF\n"
    program = Eikogram::Postscript.parse(source)
    output = Eikogram::Postscript.serialize(program)

    expect(program.header.comments).to be_empty
    expect(output.scan(/^%%EOF$/)).to eq(["%%EOF"])
    expect(output).to end_with("%%EndComments\nshowpage\n%%EOF\n")
  end

  it "adds a closing EOF when the source has none" do
    source = "%!PS-Adobe-3.0\n%%Title: x\n%%EndComments\n1 2 add pop\n"
    output = Eikogram::Postscript.serialize(Eikogram::Postscript.parse(source))

    expect(output).to end_with("pop\nshowpage\n%%EOF\n")
    expect(Eikogram::Postscript.serialize(Eikogram::Postscript.parse(output)))
      .to eq(output)
  end

  it "closes the outer document after an embedded EOF" do
    body = "%%BeginDocument: inset.eps\n%%EOF\n%%EndDocument\n"
    output = Eikogram::Postscript.serialize(Eikogram::Postscript.parse("%%EndComments\n#{body}"))

    expect(output).to end_with("#{body}showpage\n%%EOF\n")
    expect(Eikogram::Postscript.serialize(Eikogram::Postscript.parse(output)))
      .to eq(output)
  end

  ["%%BeginDocument: x.eps\n%%EndDocument", "%%Trailer"].each do |section|
    it "honours EndComments after #{section.lines.first.chomp}",
       :aggregate_failures do
      source = "%%Title: t\n#{section}\n%%BoundingBox: 0 0 10 10\n" \
               "%%EndComments\nshowpage\n"
      program = Eikogram::Postscript.parse(source)
      output = Eikogram::Postscript.serialize(program)

      expect(program.header.bounding_box).to eq([0.0, 0.0, 10.0, 10.0])
      expect(output.lines.count("%%EndComments\n")).to eq(1)
      expect(output).to include("#{section}\n%%EndComments\nshowpage\n")
    end
  end

  it "keeps an embedded EndComments out of an unterminated outer header" do
    body = "%%BeginDocument: x.eps\n%%Title: inner\n%%EndComments\n" \
           "%%EndDocument\nshowpage\n"
    program = Eikogram::Postscript.parse("%%Title: outer\n#{body}")

    expect(program.header.title).to eq("outer")
    expect(Eikogram::Postscript.serialize(program))
      .to end_with("%%EndComments\n#{body}%%EOF\n")
  end

  it "keeps body continuations out of the header without EndComments" do
    header = "%%DocumentFonts: Helvetica\n%%+ Courier\n%%BeginSetup\n"
    body = "0\npop\n\n%%+ orphan\n%%+ another\n" \
           "%%Vendor: first\n\n%%+ detached\n%%Vendor: last\nshowpage\n"
    program = Eikogram::Postscript.parse("#{header}#{body}")
    output = Eikogram::Postscript.serialize(program)
    serialized_header, serialized_body = output.split("%%EndComments\n", 2)

    expect(program.header.document_fonts).to eq(%w[Helvetica Courier])
    expect(program.header.comments).to eq([["BeginSetup", nil]])
    body_comments = /^%%(?:Vendor:|\+ orphan|\+ detached)/
    expect(serialized_header).not_to match(body_comments)
    expect(serialized_body).to eq("#{body}%%EOF\n")
    expect(Eikogram::Postscript.serialize(Eikogram::Postscript.parse(output)))
      .to eq(output)
  end

  context "with an embedded EndComments after executable code" do
    let(:body) do
      <<~PS
        0
        pop
        %%Page: 1 1
        %%BeginDocument: inset.eps
        %%Title: Embedded title
        %%+ details
        %%EndComments
        %%EndDocument
        showpage
      PS
    end

    it "keeps the embedded document and its comments in the body" do
      program = Eikogram::Postscript.parse("%%Title: Outer title\n#{body}")
      output = Eikogram::Postscript.serialize(program)
      header, output_body = output.split("%%EndComments\n", 2)

      expect(program.header.title).to eq("Outer title")
      expect(program.header.comments).to be_empty
      expect(header).not_to match(/^%%(?:Page:|BeginDocument:|\+)/)
      expect(output_body).to eq("#{body}%%EOF\n")
      expect(Eikogram::Postscript.serialize(Eikogram::Postscript.parse(output)))
        .to eq(output)
    end
  end

  it "keeps EndComments on an executable line in the body" do
    program = Eikogram::Postscript.parse("0 pop %%EndComments\nshowpage\n")
    output = Eikogram::Postscript.serialize(program)

    expect(output.split("%%EndComments\n", 2).last)
      .to eq("0\npop\n%%EndComments\nshowpage\n%%EOF\n")
  end

  it "classifies the same DSC keyword by its position" do
    body = "%%BeginCustom\n%%Title:  Body title\n%%+ detail\n" \
           "%%EndCustom\nshowpage\n"
    source = "%%Title: Header title\n%%EndComments\n#{body}"
    program = Eikogram::Postscript.parse(source)
    header, output_body = Eikogram::Postscript.serialize(program)
      .split("%%EndComments\n", 2)
    sections = program.body.grep(Eikogram::Postscript::Model::Program::Section)

    expect(program.header.title).to eq("Header title")
    expect(header.lines.grep(/^%%Title:/)).to eq(["%%Title: Header title\n"])
    expect(output_body).to eq("#{body}%%EOF\n")
    expect(sections.map(&:keyword)).to eq(%w[BeginCustom EndCustom])
  end

  context "with page setup comments" do
    let(:pages) do
      <<~PS
        %%Page: first 1
        %%BeginPageSetup
        %%PageMedia: Executive
        %%PageBoundingBox: 26 74 514 605
        1
        setlinewidth
        %%EndPageSetup
        showpage
        %%Page: second 2
        %%BeginPageSetup
        %%PageMedia: A4
        %%PageBoundingBox: 0 0
        %%+ 595 842
        2
        setlinewidth
        %%EndPageSetup
        showpage
      PS
    end
    let(:source) do
      "%%DocumentMedia: Executive 540 720 0 () ()\n%%EndComments\n#{pages}"
    end
    let(:program) { Eikogram::Postscript.parse(source) }
    let(:output) { Eikogram::Postscript.serialize(program) }

    it "keeps page metadata out of the document header" do
      comments = [["DocumentMedia", "Executive 540 720 0 () ()"]]
      expect(program.header.comments).to eq(comments)
      expect(output.split("%%EndComments\n").first)
        .not_to match(/^%%(?:Page|BeginPageSetup|EndPageSetup|\+)/)
    end

    it "preserves setup comments, continuations and code on their own page" do
      expect(output).to include("%%EndComments\n#{pages}")
      expect(Eikogram::Postscript.serialize(Eikogram::Postscript.parse(output)))
        .to eq(output)
    end

    it "keeps the img.ps page setup after its page marker" do
      source = read_fixture("ps2svg/img.ps")
      output = Eikogram::Postscript.serialize(Eikogram::Postscript.parse(source))
      source_header, source_body = source.split("%%EndComments\n", 2)
      header, body = output.split("%%EndComments\n", 2)

      expect(header.lines.grep(/^%%/)).to match_array(
        source_header.lines.grep(/^%%/),
      )
      expect(body.lines.grep(/^%%/)).to eq(source_body.lines.grep(/^%%/))
    end
  end

  context "with resource comments and a page trailer" do
    let(:body) do
      <<~PS
        %%BeginProlog
        %%BeginResource:  procset Foo 1.0 0
        /foo
        {
        1
        }
        def
        %%EndResource
        %%EndProlog
        %%BeginSetup
        %%IncludeResource:  font Helvetica
        %%EndSetup
        %%Page: 1 1
        showpage
        %%PageTrailer
        %%Trailer
        %%EOF
      PS
    end

    it "preserves their spelling and position in the body" do
      program = Eikogram::Postscript.parse("%%Pages: 1\n%%EndComments\n#{body}")
      output = Eikogram::Postscript.serialize(program)

      expect(output.split("%%EndComments\n", 2).last).to eq(body)
      expect(program.header.comments).to be_empty
      expect(Eikogram::Postscript.serialize(Eikogram::Postscript.parse(output)))
        .to eq(output)
    end
  end

  context "with a DSC document" do
    let(:source) do
      <<~PS
        %!PS-Adobe-3.0 EPSF-3.0
        %%Creator: Example writer
        %%CreationDate: 2026-12-11
        %%LanguageLevel: 2
        %%BoundingBox: 0 0 200 150
        %%Title: Two pages
        %%Pages: 2 1
        %%DocumentFonts: Helvetica
        %%+ Times-Roman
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
        %%Page:   (First page)  1
        showpage
        %%Page: second 2
        showpage
        %%Trailer
        %%EOF
      PS
    end
    let(:program) { Eikogram::Postscript.parse(source) }
    let(:serialized) { Eikogram::Postscript.serialize(program, eps: true) }
    let(:reparsed) { Eikogram::Postscript.parse(serialized) }

    def body_snapshot(body)
      body.map do |node|
        if node.is_a?(Eikogram::Postscript::Model::Program::DSCMarker)
          [node.class, node.text, node.keyword, node.value]
        else
          Marshal.dump(node)
        end
      end
    end

    it "preserves the typed header, comments and complete body" do
      expect(reparsed.header.to_h).to eq(program.header.to_h)
      expect(body_snapshot(reparsed.body)).to eq(body_snapshot(program.body))
      expect(Eikogram::Postscript.serialize(reparsed, eps: true))
        .to eq(serialized)
    end

    it "writes the markers unchanged and in their original order" do
      marker_pattern = /^%%(?:Page:|(?:Begin|End)(?:Prolog|Setup)|Trailer)/
      expect(serialized.lines.grep(marker_pattern))
        .to eq(source.lines.grep(marker_pattern))
      expect(serialized).to include("%%Vendor: first: value\n%%+ more detail\n")
      expect(serialized.scan("%%Vendor:").length).to eq(2)
      expect(serialized.scan(/^showpage$/).length).to eq(2)
    end
  end

  {
    "a typed numeric header comment" => "%%Pages: 1",
    "a colon-less header comment" => "%%BeginSetup",
    "an ordinary comment" => "% separator",
  }.each do |boundary, line|
    context "with an orphan after #{boundary}" do
      let(:source) do
        <<~PS
          %%DocumentFonts: Helvetica
          %%+ Courier
          #{line}
          %%+ orphan
          %%+ another
          %%Vendor: first
          #{line}
          %%+ third
          %%Vendor: last
          showpage
        PS
      end

      let(:expected_comments) do
        comments = [
          ["+", "orphan"], ["+", "another"], ["Vendor", "first"],
          ["+", "third"], ["Vendor", "last"]
        ]
        if line == "%%BeginSetup"
          comments.insert(0, ["BeginSetup", nil])
          comments.insert(4, ["BeginSetup", nil])
        end
        comments
      end

      it "preserves orphan DSC continuations" do
        program = Eikogram::Postscript.parse(source)
        output = Eikogram::Postscript.serialize(program)
        reparsed = Eikogram::Postscript.parse(output)

        expect(reparsed.header.document_fonts).to eq(%w[Helvetica Courier])
        expect(reparsed.header.comments).to eq(expected_comments)
        expect(reparsed.header.custom).to eq(program.header.custom)
        expect(Eikogram::Postscript.serialize(reparsed)).to eq(output)
      end
    end
  end

  {
    "Pages" => "2",
    "BoundingBox" => "0 0 10 10",
    "DocumentFonts" => "Helvetica",
  }.each do |keyword, value|
    it "keeps the deferred #{keyword} value in the trailer" do
      source = <<~PS
        %%#{keyword}: (atend)
        %%EndComments
        showpage
        %%Trailer
        %%#{keyword}: #{value}
        %%EOF
      PS
      output = Eikogram::Postscript.serialize(Eikogram::Postscript.parse(source))
      header, body = output.split("%%EndComments\n", 2)
      expect(header.lines.grep(/^%%#{keyword}:/)).to eq(
        ["%%#{keyword}: (atend)\n"],
      )
      expect(body).to include("%%Trailer\n%%#{keyword}: #{value}\n%%EOF\n")
    end
  end

  context "with noncanonical numbers in the trailer" do
    let(:declarations) do
      <<~PS
        %%BoundingBox: (atend)
        %%HiResBoundingBox: (atend)
        %%Pages: (atend)
      PS
    end

    let(:body) do
      <<~PS
        showpage
        %%Trailer
        %%BoundingBox: 0.0 0.0 10.0 10.0
        %%HiResBoundingBox: -0.0 +0 1.234567e1 10.50
        %%Pages: 002 01
        %%EOF
      PS
    end

    it "preserves the deferred headers and original numeric spelling" do
      source = "#{declarations}%%EndComments\n#{body}"
      program = Eikogram::Postscript.parse(source)
      output = Eikogram::Postscript.serialize(program)
      header, serialized_body = output.split("%%EndComments\n", 2)

      expect(program.header.to_h).to include(
        bounding_box: [0, 0, 10, 10],
        hires_bounding_box: [0, 0, 12.34567, 10.5],
        page_count: 2, pages: 1
      )
      expect(header.lines.grep(/^%%(?:BoundingBox|HiResBoundingBox|Pages):/))
        .to eq(declarations.lines)
      expect(serialized_body).to eq(body)
      expect(Eikogram::Postscript.serialize(Eikogram::Postscript.parse(output)))
        .to eq(output)
    end
  end

  it "writes an edited page count even if a pre-trailer marker matches it" do
    source = "%%Pages: (atend)\n%%EndComments\n%%Pages: 3\n" \
             "showpage\n%%Trailer\n%%Pages: 2\n"
    program = Eikogram::Postscript.parse(source)
    edited = program.with(header: program.header.with(page_count: 3))
    header = Eikogram::Postscript.serialize(edited).split("%%EndComments\n").first

    expect(header.lines.grep(/^%%Pages:/)).to eq(["%%Pages: 3\n"])
  end

  it "round-trips DSC markers beside their array instead of as operands" do
    source = "[\n%%BeginSetup\n%%+ more\n1\n%%EndSetup\n] pop\nshowpage\n"
    serialized = Eikogram::Postscript.serialize(Eikogram::Postscript.parse(source))
    reparsed = Eikogram::Postscript.parse(serialized)
    markers = reparsed.body.grep(Eikogram::Postscript::Model::Program::Section)
    array = reparsed.body.grep(Eikogram::Postscript::Model::Literals::ArrayLiteral).first

    expect(markers.map(&:text)).to eq(["BeginSetup\n%%+ more", "EndSetup"])
    expect(array.elements.map(&:value)).to eq([1])
    expect(Eikogram::Postscript.serialize(reparsed)).to eq(serialized)
  end
end
