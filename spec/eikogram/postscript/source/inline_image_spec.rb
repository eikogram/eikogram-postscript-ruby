# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::Source::InlineImage do
  let(:ps) { Eikogram::Postscript }
  let(:hex_reader) do
    "/s 4 string def 4 2 8 [4 0 0 2 0 0] " \
      "{currentfile s readhexstring pop} image"
  end

  literal_sources = {
    "readstring" => "currentfile 2 string readstring(ab)pop",
    "image" => "1 1 8 [1 0 0 -1 0 1] currentfile image(a)pop",
    "imagemask" => "1 1 true [1 0 0 -1 0 1] currentfile imagemask(a)pop",
    "colorimage" => "1 1 8 [1 0 0 -1 0 1] currentfile false 3 " \
                    "colorimage(abc)pop",
  }
  suffixes = ["<6162>", "/name", "[1]", "{1}", "<< /x 1 >>", "% comment\n",
              "%%Marker\n"]
  short_image_tails = { "showpage" => "showpage\n", "EOF" => "" }
  short_rows = %w[00001020 00001020000000]
  named_dimensions = "/s 4 string def /w 4 def /h 2 def w h 8 " \
                     "[w 0 0 h 0 0] {currentfile s readhexstring pop} image"
  hex_image = "8 [4 0 0 2 0 0] {currentfile s readhexstring pop} image"
  draw = "/draw {4 2 8 [4 0 0 2 0 0] " \
         "{currentfile 4 string readhexstring pop} image} def"
  hex_rows = ["1234e567\n00000000", "00001020\n00000001"]
  page_lines = "1 1 l " * 70
  binary_tails = {
    4 => "10 20 moveto 30 40 lineto stroke showpage",
    400 => "showpage",
  }
  hex_filter = "currentfile /ASCIIHexDecode filter"
  hex_dictionary = "<< /ImageType 1 /Width 4 /Height 2 /BitsPerComponent 8 " \
                   "/ImageMatrix [4 0 0 2 0 0] /Decode [0 1] " \
                   "/DataSource #{hex_filter} >> image"
  same_line_tails = {
    "a short exponent-like row before showpage" => ["1234e567", "showpage"],
    "a short zero-padded row before showpage" => ["00001020", "showpage"],
    "a short split row before fill" => ["0000 1020", "fill\nshowpage"],
    "a row missing one digit before fill" =>
      ["000010200000000", "fill\nshowpage"],
    "two rows before showpage" => ["1234e567 00000000", "showpage"],
    "leading zeros before showpage" => ["00001020 00000001", "showpage"],
    "a split final row before grestore" =>
      ["00001020\n0000 0001", "grestore\nshowpage"],
    "a split final row before a path command" =>
      ["00001020\n0000 0001", "moveto\nshowpage"],
  }

  %i[ruby native].each do |engine|
    context "with the #{engine} lexer" do
      before do
        skip "parsanol native engine unavailable" if engine == :native &&
          !Eikogram::Postscript::Source::NativeEngine.available?
      end

      literal_sources.each do |reader, source|
        it "round-trips a string immediately after #{reader} as a literal" do
          program = ps.parse(source, engine: engine)
          literal = program.body[-2]
          expect(literal).to be_a(ps::Model::Literals::StringLiteral)
          output = ps.serialize(program)
          reparsed = ps.parse(output, engine: engine)
          expect(reparsed.body[-3]).to eq(literal)
          expect(reparsed.body[-2].keyword).to eq("pop")
          expect(reparsed.body.grep(ps::Model::Program::InlineData)).to be_empty
          expect(ps.serialize(reparsed)).to eq(output)
        end
      end

      suffixes.each do |suffix|
        it "keeps #{suffix.inspect} after readstring out of inline data" do
          source = "currentfile 2 string readstring#{suffix} pop showpage"
          program = ps.parse(source, engine: engine)
          output = ps.serialize(program)
          reparsed = ps.parse(output, engine: engine)
          expect(reparsed.body.map(&:class)).to eq(program.body.map(&:class))
          expect(reparsed.body[-2].keyword).to eq("pop")
          expect(ps.serialize(reparsed)).to eq(output)
        end
      end

      it "keeps the added showpage out of a reader at EOF" do
        program = ps.parse("currentfile 2 string readstring", engine: engine)
        output = ps.serialize(program)
        reparsed = ps.parse(output, engine: engine)
        expect(reparsed.body.last.keyword).to eq("showpage")
        expect(ps.serialize(reparsed)).to eq(output)
      end

      it "allows a copied program to supply the reader's payload" do
        program = ps.parse("currentfile 2 string readstring", engine: engine)
        data = ps::Model::Program::InlineData.new("()")
        output = ps.serialize(program.append(data))
        expect(ps.parse(output, engine: engine).body[-2].bytes).to eq("()")
      end

      it "keeps normal line breaks for an image with a literal source" do
        source = "currentfile pop 1 1 8 [1 0 0 -1 0 1] (x) image(a)pop"
        output = ps.serialize(ps.parse(source, engine: engine))
        expect(output).to include("image\n(a)\npop\n")
      end

      {
        "a binary image wrapped by a bound image procedure" =>
          ["/image {gsave image grestore} bind def 4 1 8 [4 0 0 1 0 0] " \
           "{currentfile 4 string readstring pop} image", "\x00}\n%".b],
        "a terminated ASCIIHexDecode image" =>
          ["4 2 8 [4 0 0 2 0 0] #{hex_filter} image", "1234e567\n00000000>"],
        "a terminated ASCIIHexDecode dictionary" =>
          [hex_dictionary, "00001020\n00000001\n>"],
        "a short ASCIIHexDecode stream" =>
          [hex_dictionary, "0000102>"],
        "a direct readhexstring with a four-byte buffer" =>
          ["/s 4 string def currentfile s readhexstring", "1234e567"],
        "a binary payload starting with a string delimiter" =>
          ["currentfile 4 string readstring", "(ab)"],
        "a raw row procedure" =>
          ["4 2 8 [4 0 0 -2 0 2] {currentfile 4 string readstring pop} image",
           "\x00}\n%\xFF(> ".b],
        "hex rows resembling an overflowing exponent" =>
          ["/s 4 string def 4 2 8 [4 0 0 2 0 0] " \
           "{currentfile s readhexstring pop} image", "1234e567\n00000000"],
        "hex rows with leading zeros" =>
          ["/s 4 string def 4 2 8 [4 0 0 2 0 0] " \
           "{currentfile s readhexstring pop} image", "00001020\n00000001"],
        "wrapped hex samples with an explicit buffer size" =>
          ["2 1 8 [2 0 0 1 0 0] {currentfile 2 string readhexstring pop} image",
           " aB\t0\nF"],
        "colon-separated hex samples" =>
          ["4 2 8 [4 0 0 2 0 0] {currentfile 4 string readhexstring pop} image",
           "00:00:10:20\n00:00:00:01"],
        "hyphen-separated hex samples" =>
          ["4 2 8 [4 0 0 2 0 0] {currentfile 4 string readhexstring pop} image",
           "0000-1020\n0000-0001"],
        "a comment between hex rows" =>
          ["/s 4 string def 4 2 8 [4 0 0 2 0 0] " \
           "{currentfile s readhexstring pop} image",
           "00001020\n% row two\n00000001"],
        "exponent-like samples read by a named procedure" =>
          ["/r {currentfile 4 string readhexstring pop} def " \
           "4 2 8 [4 0 0 2 0 0] {r} image", "1234e567\n00000000"],
        "leading zeros read by a named procedure" =>
          ["/r {currentfile 4 string readhexstring pop} def " \
           "4 2 8 [4 0 0 2 0 0] {r} image", "00001020\n00000001"],
        "exponent-like hex rows with named dimensions" =>
          [named_dimensions, "1234e567\n00000000"],
        "leading zeros with named dimensions" =>
          [named_dimensions, "00001020\n00000001"],
        "a hex procedure defined through bind def shorthand" =>
          ["/s 4 string def /bd {bind def} bind def " \
           "/r {currentfile s readhexstring pop} bd " \
           "4 2 8 [4 0 0 2 0 0] {r} image", "1234e567\n00000000"],
        "a hex procedure supplied by load" =>
          ["/r {currentfile 4 string readhexstring pop} bind def " \
           "4 2 8 [4 0 0 2 0 0] /r load image", "1234e567\n00000000"],
        "a hex image dictionary supplied by load" =>
          ["/img << /ImageType 1 /Width 4 /Height 2 /BitsPerComponent 8 " \
           "/ImageMatrix [4 0 0 2 0 0] /Decode [0 1] " \
           "/DataSource {currentfile 4 string readhexstring pop} >> def " \
           "/img load image", "1234e567\n00000000"],
        "three planar hex sources" =>
          ["/r {currentfile 4 string readhexstring pop} def " \
           "4 2 8 [4 0 0 2 0 0] {r} {r} {r} true 3 colorimage",
           "1234e567\n00000000\n00000000\n00000000\n00000000\n00000000"],
        "hex rows after a call to a drawing procedure" =>
          ["/s 4 string def /draw { 4 2 8 [4 0 0 2 0 0] " \
           "{currentfile s readhexstring pop} image } def draw",
           "1234e567\n00000000"],
        "a bound binary row procedure" =>
          ["1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile 1 string readstring pop} bind image", "}"],
        "a bound colorimage procedure with a named buffer" =>
          ["/row 3 string def 1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile row readstring pop} bind false 3 colorimage", "}%>"],
        "an ASCII85 procedure that reads the filtered file" =>
          ["1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile /ASCII85Decode filter 1 string readstring pop} image",
           "!!~>"],
        "an ASCII85 reader that tests the readstring flag" =>
          ["1 1 8 [1 0 0 -1 0 1] {currentfile /ASCII85Decode filter " \
           "1 string readstring {} if} image", "!!~>"],
        "a binary reader that branches on the readstring flag" =>
          ["/row 1 string def 1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile row readstring {} {} ifelse} bind image", "}"],
        "a bound ASCII85 procedure that reads into a named buffer" =>
          ["/row 1 string def 1 1 8 [1 0 0 -1 0 1] " \
           "{currentfile /ASCII85Decode filter row readstring pop} bind image",
           "!!~>"],
        "binary RGB bytes that spell an operator" =>
          ["1 1 8 [1 0 0 -1 0 1] currentfile false 3 colorimage", "add"],
        "an ASCII85 RGB stream" =>
          ["1 1 8 [1 0 0 -1 0 1] currentfile /ASCII85Decode filter " \
           "false 3 colorimage", "!!!!~>"],
        "byte-padded mask rows" =>
          ["9 2 true [9 0 0 -2 0 2] currentfile imagemask", "}}}}"],
        "a raw image dictionary" =>
          ["<< /ImageType 1 /Width 1 /Height 1 /BitsPerComponent 8 " \
           "/ImageMatrix [1 0 0 -1 0 1] /Decode [0 1 0 1 0 1] " \
           "/DataSource currentfile >> image", "%%}"],
        "an ASCII85 image dictionary" =>
          ["<< /ImageType 1 /Width 4 /Height 1 /BitsPerComponent 8 " \
           "/ImageMatrix [4 0 0 -1 0 1] /Decode [0 1] " \
           "/DataSource currentfile /ASCII85Decode filter >> image",
           "!!%\n>(~>"],
        "an explicit byte count" =>
          ["currentfile 4 string readstring", "\n}\x80%".b],
      }.each do |name, (reader, bytes)|
        it "preserves #{name} and resumes immediately after the payload" do
          source = "#{reader}\r\n#{bytes}showpage"
          tokens = ps.tokenize(source, engine: engine)
          expect(tokens[-2]).to have_attributes(type: :inline_data,
                                                position: [2, 1], value: bytes)
          expect(tokens[-2].value.encoding).to eq(Encoding::BINARY)
          program = ps.parse(source, engine: engine)
          expect(program.body[-2].bytes).to eq(bytes)
          expect(program.body.last.keyword).to eq("showpage")
          output = ps.serialize(program)
          expect(output).to include("\n#{bytes}\n")
          expect(ps.parse(output, engine: engine).body[-2].bytes).to eq(bytes)
        end
      end

      same_line_tails.each do |name, (samples, tail)|
        it "preserves #{name} when code follows on the same line" do
          source = "#{hex_reader}\n#{samples} #{tail}\n"
          program = ps.parse(source, engine: engine)
          data = program.body.grep(ps::Model::Program::InlineData)
          expect(data.map(&:bytes)).to eq([samples])
          output = ps.serialize(program)
          expect(output).to include("image\n#{samples}\n#{tail}\n")
          expect(ps.serialize(ps.parse(output, engine: engine))).to eq(output)
        end
      end

      {
        "an image after many sibling calls" =>
          "/l {lineto} def /page {0 0 moveto #{page_lines}stroke " \
          "4 2 #{hex_image}} def page",
        "an image under stopped" => "{4 2 #{hex_image}} stopped",
        "a width computed by div and cvi" => "8 2 div cvi 2 #{hex_image}",
        "rows read by repeat" =>
          "2 {currentfile s readhexstring pop pop} repeat",
        "rows read by for" =>
          "0 1 1 {pop currentfile s readhexstring pop pop} for",
        "one image per iteration" =>
          "2 {4 1 8 [4 0 0 1 0 0] " \
          "{currentfile s readhexstring pop} image} repeat",
        "a filtered image" => "4 2 8 [4 0 0 2 0 0] #{hex_filter} image",
        "a filtered image dictionary" => hex_dictionary,
        "a dictionary built with currentdict" =>
          "8 dict begin /ImageType 1 def /Width 4 def /Height 2 def " \
          "/BitsPerComponent 8 def /Decode [0 1] def " \
          "/ImageMatrix [4 0 0 2 0 0] def " \
          "/DataSource {currentfile s readhexstring pop} def " \
          "currentdict end image",
        "an image run by exec" => "{4 2 #{hex_image}} exec",
        "an image run by repeat" => "1 {4 2 #{hex_image}} repeat",
        "a direct readhexstring" =>
          "/s 8 string def currentfile s readhexstring",
        "a bound image wrapper" =>
          "/image {gsave image grestore} bind def 4 2 #{hex_image}",
        "an image in an if" => "true {4 2 #{hex_image}} if",
        "an image in the first ifelse branch" =>
          "true {4 2 #{hex_image}} {newpath} ifelse",
        "an image in the second ifelse branch" =>
          "false {newpath} {4 2 #{hex_image}} ifelse",
        "an alias for the image operator" =>
          "/I /image load def 4 2 8 [4 0 0 2 0 0] " \
          "{currentfile s readhexstring pop} I",
        "a dimension assigned by store" =>
          "/h 2 store 4 h #{hex_image}",
        "a drawing procedure defined in userdict" =>
          "userdict begin /s 4 string def " \
          "/draw {4 2 #{hex_image}} def end draw",
        "a second drawing procedure" =>
          "/a {4 2 #{hex_image}} def /b {gsave a grestore} def b",
        "a computed height" =>
          "4 1 1 add #{hex_image}",
        "integer expressions for width and height" =>
          "2 2 mul 9 1 sub 4 idiv #{hex_image}",
        "a named currentfile" =>
          "/f currentfile def 4 2 8 [4 0 0 2 0 0] " \
          "{f s readhexstring pop} image",
        "a reader taking its buffer from the stack" =>
          "/rp 4 string def " \
          "/readstring2 {currentfile exch readhexstring pop} bind def " \
          "4 2 8 [4 0 0 2 0 0] {rp readstring2} image",
        "a graphics state wrapper" =>
          "/d { gsave 4 2 #{hex_image} grestore } def d",
        "dimensions assigned by exch def" =>
          "4 2 /h exch def /w exch def w h #{hex_image}",
        "dimensions passed to the drawing procedure" =>
          "/d { #{hex_image} } def 4 2 d",
        "dimensions bound inside the drawing procedure" =>
          "/d { /h exch def /w exch def w h #{hex_image} } def 4 2 d",
      }.each do |name, reader|
        hex_rows.each do |samples|
          it "preserves #{samples.inspect} with #{name}" do
            source = "/s 4 string def #{reader}\n#{samples}\nshowpage\n"
            program = ps.parse(source, engine: engine)
            expect(program.body[-2]).to be_a(ps::Model::Program::InlineData)
            expect(program.body[-2].bytes).to eq(samples)
            expect(program.body.last.keyword).to eq("showpage")
            output = ps.serialize(program)
            reparsed = ps.parse(output, engine: engine)
            expect(reparsed.body[-2].bytes).to eq(samples)
          end
        end
      end

      {
        "put" => "userdict /P 9 dict dup begin #{draw} end put",
        "exch def" => "9 dict begin #{draw} currentdict end /P exch def",
        "currentdict end def" => "9 dict begin #{draw} /P currentdict end def",
        "store" => "/P 9 dict store P begin #{draw} end",
        "get" => "/P 9 dict def userdict /P get begin #{draw} end",
      }.each do |operator, prolog|
        hex_rows.each do |samples|
          it "preserves #{samples.inspect} in a dictionary using #{operator}" do
            source = "#{prolog} P begin draw\n#{samples}\nend showpage\n"
            program = ps.parse(source, engine: engine)
            data = program.body.grep(ps::Model::Program::InlineData)
            expect(data.map(&:bytes)).to eq([samples])
            expect(program.body[-4]).to be_a(ps::Model::InvokeProcedure)
            output = ps.serialize(program)
            expect(output).to include("draw\n#{samples}\nend\nshowpage\n")
            expect(ps.serialize(ps.parse(output, engine: engine))).to eq(output)
          end
        end
      end

      it "does not read data for unselected image branches" do
        source = "false {#{hex_reader}} if 0 0 moveto " \
                 "true {newpath} {#{hex_reader}} ifelse showpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(program.body.last.keyword).to eq("showpage")
      end

      it "leaves code alone after zero repetitions" do
        source = "0 {#{hex_reader}} repeat 0 0 moveto showpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(ps.serialize(program)).to include("repeat\n0\n0\nmoveto\n")
      end

      it "uses the dimensions supplied for each call" do
        source = "/s 4 string def /d { gsave /h exch def /w exch def " \
                 "w h 8 [w 0 0 h 0 0] {currentfile s readhexstring pop} " \
                 "image grestore } bind def\n" \
                 "4 1 d\n1234e567\n4 2 d\n00001020 00000001 showpage\n"
        program = ps.parse(source, engine: engine)
        data = program.body.grep(ps::Model::Program::InlineData)
        expect(data.map(&:bytes)).to eq(["1234e567", "00001020 00000001"])
        expect(program.body.last.keyword).to eq("showpage")
      end

      it "keeps recursive calls from reaching a later reader in the body" do
        source = "/a { b #{hex_reader} } def /b { a } def a\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(program.body.last.keyword).to eq("showpage")
      end

      it "unwinds a dictionary opened by a recursive call" do
        source = "/P 5 dict def P begin /draw { #{hex_reader} } def end " \
                 "/draw {newpath} def /a { P begin a end } def " \
                 "a draw\n10 20 moveto showpage"
        program = ps.parse(source, engine: engine)
        call = program.body.grep(ps::Model::InvokeProcedure).last
        expect(call.procedure.body.map(&:keyword)).to eq(["newpath"])
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
      end

      it "rechecks a previously neutral helper after redefining its callee" do
        source = "/a {1 pop} def /b {a} def b /a {#{hex_reader}} def " \
                 "b\n1234e567\n00000000\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.body[-2].bytes).to eq("1234e567\n00000000")
      end

      it "restores the caller's scope after a wrapped image" do
        source = "/draw {newpath} def /P 9 dict dup def begin " \
                 "/draw { #{hex_reader} } def end " \
                 "/B { P begin } def /paint { B draw end } def " \
                 "paint\n1234e567\n00000000\ndraw 0 0 moveto showpage\n"
        program = ps.parse(source, engine: engine)
        data = program.body.grep(ps::Model::Program::InlineData)
        expect(data.map(&:bytes)).to eq(["1234e567\n00000000"])
        expect(program.body[-5].procedure).to equal(program.body[1])
        expect(ps.serialize(program)).to include("draw\n0\n0\nmoveto\nshowpage")
      end

      binary_tails.each do |size, tail|
        it "closes the scope of a #{size}-byte reader after many calls" do
          source = "/P 5 dict def P begin /l {lineto} def " \
                   "/draw {#{size} 1 8 [4 0 0 1 0 0] " \
                   "{currentfile #{size} string readstring pop} image} def " \
                   "end /draw {newpath} def /page {P begin 0 0 moveto " \
                   "#{'1 1 l ' * 70}stroke end} def page draw\n#{tail}\n"
          program = ps.parse(source, engine: engine)
          draw = program.body.grep(ps::Model::InvokeProcedure).last
          expect(draw.procedure.body.map(&:keyword)).to eq(["newpath"])
          expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
          output = ps.serialize(program)
          expect(output).to include("draw\n#{tail.tr(' ', "\n")}\n")
        end
      end

      it "restores the outer procedure after a local binary reader" do
        source = "/draw { newpath } def 1 dict begin " \
                 "/draw { currentfile 20 string readstring pop } def " \
                 "end draw\nshowpage\n"
        program = ps.parse(source, engine: engine)
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(program.body[-2].procedure).to equal(program.body[1])
        expect(program.body.last.keyword).to eq("showpage")
        output = ps.serialize(program)
        expect(output).to include("end\ndraw\nshowpage\n")
        expect(ps.serialize(ps.parse(output, engine: engine))).to eq(output)
      end

      it "keeps code after a hex reader goes out of scope" do
        source = "/draw { newpath } def 1 dict begin " \
                 "/draw { #{hex_reader} } def draw\n1234e567 00000000\n" \
                 "end draw\n10 20 moveto\nshowpage\n"
        program = ps.parse(source, engine: engine)
        data = program.body.grep(ps::Model::Program::InlineData)
        expect(data.map(&:bytes)).to eq(["1234e567 00000000"])
        expect(ps.serialize(program)).to include(
          "end\ndraw\n10\n20\nmoveto\nshowpage\n",
        )
      end

      it "restores a shadowed reader across nested dictionaries" do
        source = "/draw { #{hex_reader} } def 1 dict begin " \
                 "draw\n1234e567 00000000\n" \
                 "1 dict begin /draw { newpath } def draw end " \
                 "draw\n00001020 00000001\nend showpage\n"
        program = ps.parse(source, engine: engine)
        data = program.body.grep(ps::Model::Program::InlineData)
        expect(data.map(&:bytes)).to eq(
          ["1234e567 00000000", "00001020 00000001"],
        )
      end

      hex_rows.each do |samples|
        it "reads #{samples.inspect} after reopening a prolog dictionary" do
          source = "%%BeginProlog\n/P 5 dict def P begin /s 4 string def " \
                   "/w 4 def /h 2 def " \
                   "/row {currentfile s readhexstring pop} def " \
                   "/draw {w h 8 [w 0 0 h 0 0] {row} image} def end\n" \
                   "%%EndProlog\nP begin draw\n#{samples}\nend showpage\n"
          program = ps.parse(source, engine: engine)
          expect(program.body[-4]).to be_a(ps::Model::InvokeProcedure)
          expect(program.body[-3].bytes).to eq(samples)
          output = ps.serialize(program)
          expect(output).to include("draw\n#{samples}\nend\nshowpage\n")
          expect(ps.serialize(ps.parse(output, engine: engine))).to eq(output)
        end
      end

      it "retains a dictionary populated before its def" do
        source = "/P 2 dict dup begin /draw { #{hex_reader} } def end def " \
                 "P begin draw\n1234e567 00000000\nend showpage\n"
        program = ps.parse(source, engine: engine)
        expect(program.body[-4]).to be_a(ps::Model::InvokeProcedure)
        expect(program.body[-3].bytes).to eq("1234e567 00000000")
      end

      it "retains definitions only on the original dictionary object" do
        source = "/P << >> def P begin /draw { #{hex_reader} } def end " \
                 "/alias P def /P << >> def P begin /draw { newpath } def " \
                 "draw 0 0 moveto end " \
                 "alias begin draw\n1234e567 00000000\nend showpage\n"
        program = ps.parse(source, engine: engine)
        expect(program.body[-4]).to be_a(ps::Model::InvokeProcedure)
        expect(program.body[-3].bytes).to eq("1234e567 00000000")
        expect(ps.serialize(program)).to include("draw\n0\n0\nmoveto\nend\n")
      end

      it "keeps dictionaries with the same name in different scopes distinct" do
        source = "/P 2 dict def P begin /draw { #{hex_reader} } def end " \
                 "1 dict begin /P 1 dict def P begin /draw {newpath} def " \
                 "end P begin draw 0 0 moveto end end " \
                 "P begin draw\n00001020 00000001\nend showpage\n"
        program = ps.parse(source, engine: engine)
        calls = program.body.grep(ps::Model::InvokeProcedure)
        expect(calls.map(&:procedure)).to eq(
          program.body.grep(ps::Model::Literals::Procedure).reverse,
        )
        data = program.body.grep(ps::Model::Program::InlineData)
        expect(data.map(&:bytes)).to eq(["00001020 00000001"])
      end

      short_image_tails.each do |boundary, tail|
        it "preserves a short hex image before #{boundary}" do
          source = "#{hex_reader}\n00001020\n#{tail}"
          program = ps.parse(source, engine: engine)
          expect(program.body.last.keyword).to eq("showpage") unless tail.empty?
          output = ps.serialize(program)
          expect(output).to include("image\n00001020\nshowpage\n")
          expect(ps.serialize(ps.parse(output, engine: engine))).to eq(output)
        end
      end

      short_rows.each do |samples|
        it "keeps path operands after #{samples} on the same line" do
          source = "#{hex_reader}\n#{samples} 0 0 moveto stroke\n"
          program = ps.parse(source, engine: engine)
          data = program.body.grep(ps::Model::Program::InlineData)
          expect(data.map(&:bytes)).to eq([samples])
          expect(ps.serialize(program)).to include(
            "image\n#{samples}\n0\n0\nmoveto\nstroke\n",
          )
        end

        it "keeps the drawing code intact after a short row of #{samples}" do
          source = "#{hex_reader}\n#{samples}\n" \
                   "0 0 moveto 10 10 lineto stroke\n"
          program = ps.parse(source, engine: engine)
          data = program.body.grep(ps::Model::Program::InlineData)
          expect(data.map(&:bytes)).to eq([samples])
          expect(ps.serialize(program)).to include(
            "image\n#{samples}\n0\n0\nmoveto\n10\n10\nlineto\nstroke\n",
          )
        end
      end

      it "ignores DSC between operands but retains the comments in order" do
        source = "1 %%Width\n1 8 [1 0 0 -1 0 1] {%%Row\n" \
                 "currentfile 1 string readstring %%Read\npop} %%Source\n" \
                 "image\n}\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.dsc_comments.map(&:text))
          .to eq(["%%Width", "%%Row", "%%Read", "%%Source"])
        expect(program.body[-2].bytes).to eq("}")
        expect(program.body.last.keyword).to eq("showpage")
      end

      it "ignores DSC within a dictionary's ASCII85 filter expression" do
        source = "<< /ImageType 1 /Width 1 /Height 1 /BitsPerComponent 8 " \
                 "/ImageMatrix [1 0 0 -1 0 1] /Decode [0 1] " \
                 "/DataSource %%Source\ncurrentfile %%File\n" \
                 "/ASCII85Decode %%Decode\nfilter >> %%Reader\n" \
                 "image\n!!~>showpage"
        tokens = ps.tokenize(source, engine: engine)
        expect(tokens[-2]).to have_attributes(type: :inline_data,
                                              position: [6, 1], value: "!!~>")
        program = ps.parse(source, engine: engine)
        expect(program.body[-2].bytes).to eq("!!~>")
        expect(program.dsc_comments.size).to eq(4)
      end

      it "does not require data when a procedure discards its filter" do
        source = "1 1 8 [1 0 0 -1 0 1] " \
                 "{currentfile /ASCII85Decode filter pop (x)} image\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.last.keyword).to eq("showpage")
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
      end

      it "keeps code before a later ~> when the filter was never read" do
        source = "1 1 8 [1 0 0 -1 0 1] " \
                 "{currentfile /ASCII85Decode filter pop (x)} image\n" \
                 "showpage % ~>\n"
        tokens = ps.tokenize(source, engine: engine)
        expect(tokens.last).to have_attributes(type: :operator,
                                               value: "showpage")
      end

      it "does not mistake a read from another file for an ASCII85 read" do
        source = "/other (78>) /ASCIIHexDecode filter def " \
                 "1 1 8 [1 0 0 -1 0 1] {currentfile /ASCII85Decode filter " \
                 "pop other 1 string readstring pop} image\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.last.keyword).to eq("showpage")
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
      end

      it "reports a stray brace after a bound reader discards currentfile" do
        source = "/other (78>) /ASCIIHexDecode filter def " \
                 "1 1 8 [1 0 0 -1 0 1] {currentfile pop other 1 string " \
                 "readstring pop} bind image\n}"
        expect(ps.tokenize(source, engine: engine).last.type).to eq(:proc_close)
        expect { ps.parse(source, engine: engine) }
          .to raise_error(ps::SyntaxError) { |error|
            expect(error.source_position).to eq([2, 1])
          }
      end

      it "keeps code after a read from a file already on the stack" do
        source = "(78>) /ASCIIHexDecode filter 1 string " \
                 "1 1 8 [1 0 0 -1 0 1] {currentfile pop readstring pop} " \
                 "bind image\nshowpage"
        program = ps.parse(source, engine: engine)
        expect(program.body.last.keyword).to eq("showpage")
        expect(program.body.grep(ps::Model::Program::InlineData)).to be_empty
      end

      it "counts embedded line feeds and byte columns after binary data" do
        source = "(é) 4 1 8 [4 0 0 -1 0 1] currentfile image\n".b +
          "\xFF\n\xC3\xA9showpage".b
        tokens = ps.tokenize(source, engine: engine)
        expect(tokens.last(2).map(&:position)).to eq([[2, 1], [3, 3]])
      end

      it "positions a stray brace immediately after a second payload" do
        source = "1 1 8 [1 0 0 -1 0 1] currentfile image\n}\n" \
                 "1 1 8 [1 0 0 -1 0 1] currentfile /ASCII85Decode filter " \
                 "image\n!!~>}"
        expect { ps.parse(source, engine: engine) }
          .to raise_error(Eikogram::Postscript::SyntaxError) { |error|
            expect(error.source_position).to eq([4, 5])
          }
      end

      it "keeps ASCII85 syntax out of grammar diagnostics" do
        source = "1 1 8 [1 0 0 -1 0 1] currentfile /ASCII85Decode filter " \
                 "image\n!!~>\nshowpage"
        grammar = Eikogram::Postscript::Validation::Grammar
        expect(grammar.check(source, engine: engine)).to be_empty
      end

      it "rejects truncated binary and unterminated ASCII85 data" do
        prefix = "4 1 8 [4 0 0 -1 0 1] currentfile "
        tails = ["image\nabc", "/ASCII85Decode filter image\n!!!!!"]
        tails.each do |tail|
          expect { ps.parse(prefix + tail, engine: engine) }
            .to raise_error(Eikogram::Postscript::LexError)
        end
      end

      it "leaves comments, strings and unexecuted procedures alone" do
        source = "% currentfile image\n(currentfile /ASCII85Decode filter) " \
                 "{ 1 1 8 [1 0 0 -1 0 1] currentfile image }\n} "
        expect { ps.parse(source, engine: engine) }
          .to raise_error(Eikogram::Postscript::SyntaxError) { |error|
            expect(error.source_position).to eq([3, 1])
          }
      end

      it "does not treat an unrelated currentfile as an image source" do
        source = "currentfile pop 1 1 8 [1 0 0 -1 0 1] (x) image\n}"
        expect { ps.parse(source, engine: engine) }
          .to raise_error(Eikogram::Postscript::SyntaxError)
      end
    end
  end
end
