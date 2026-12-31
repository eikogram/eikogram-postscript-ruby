# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Ps::Source::InlineImage do
  let(:ps) { Eikogram::Ps }
  let(:hex_image) do
    "/s 3 string def 3 2 8 [3 0 0 2 0 0] " \
      "{currentfile s readhexstring pop} image"
  end
  let(:drawing) { "0 0 moveto 10 10 lineto stroke showpage" }

  literal_sources = {
    "readstring" => "currentfile 2 string readstring(ab)pop",
    "image" => "1 1 8 [1 0 0 -1 0 1] currentfile image(a)pop",
    "imagemask" => "1 1 true [1 0 0 -1 0 1] currentfile imagemask(a)pop",
    "colorimage" => "1 1 8 [1 0 0 -1 0 1] currentfile false 3 " \
                    "colorimage(abc)pop",
  }
  suffixes = ["<6162>", "/name", "[1]", "{1}", "<< /x 1 >>", "% comment\n",
              "%%Marker\n"]

  hex_rows = %w[5e9999 5E9999]

  %i[ruby native].each do |engine|
    context "with the #{engine} lexer" do
      before do
        skip "parsanol native engine unavailable" if engine == :native &&
          !Eikogram::Ps::Source::NativeEngine.available?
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

      it "reads a delimiter byte after a plain mark and resumes parsing" do
        source = "[ 1 2 cleartomark\n" \
                 "currentfile 1 string readstring\n)\npop pop"
        tokens = ps.tokenize(source, engine: engine)
        expect(tokens[-3]).to have_attributes(type: :inline_data,
                                              value: ")", position: [3, 1])
        program = ps.parse(source, engine: engine)
        expect(program.body.first.keyword).to eq("[")
        expect(program.body[-3].bytes).to eq(")")
        expect(program.body.last(2).map(&:keyword)).to eq(%w[pop pop])
        reparsed = ps.parse(ps.serialize(program), engine: engine)
        expect(reparsed.body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq([")"])
      end

      it "keeps an image byte after pdfmark out of the bracket pairs" do
        source = "[ /Title (D) /DOCINFO pdfmark\n" \
                 "1 1 8 [1 0 0 -1 0 1] currentfile image\n]showpage"
        body = ps.parse(source, engine: engine).body
        expect(body.first.keyword).to eq("[")
        expect(body[-2].bytes).to eq("]")
        expect(body.last.keyword).to eq("showpage")
      end

      it "does not start a read after a mark-based dictionary in a procedure" do
        source = "{ [ /x 1 >> currentfile 1 string readstring pop }"
        procedure = ps.parse(source, engine: engine).body.first
        expect(procedure.body.last(2).map(&:keyword)).to eq(%w[readstring pop])
      end

      it "round-trips a payload inside paired brackets" do
        source = "[ currentfile 1 string readstring\n]\npop pop ]"
        program = ps.parse(source, engine: engine)
        reparsed = ps.parse(ps.serialize(program), engine: engine)
        [program, reparsed].each do |result|
          elements = result.body.first.elements
          expect(elements[-3].bytes).to eq("]")
          expect(elements.last(2).map(&:keyword)).to eq(%w[pop pop])
        end
      end

      it "keeps a literal adjacent to a reader inside paired brackets" do
        source = "[ currentfile 2 string readstring(ab) pop ]"
        program = ps.parse(source, engine: engine)
        reparsed = ps.parse(ps.serialize(program), engine: engine)
        literal = reparsed.body.first.elements[-2]
        expect(literal).to be_a(ps::Model::Literals::StringLiteral)
        expect(literal.value).to eq("ab")
      end

      it "keeps normal line breaks for an image with a literal source" do
        source = "currentfile pop 1 1 8 [1 0 0 -1 0 1] (x) image(a)pop"
        output = ps.serialize(ps.parse(source, engine: engine))
        expect(output).to include("image\n(a)\npop\n")
      end

      {
        "a binary payload starting with a string delimiter" =>
          ["currentfile 4 string readstring", "(ab)"],
        "hex rows with whitespace between digits" =>
          ["2 2 8 [2 0 0 2 0 0] {currentfile 2 string readhexstring pop} image",
           "0 aFF\n5E99"],
        "a hex image dictionary" =>
          ["<< /ImageType 1 /Width 3 /Height 2 /BitsPerComponent 8 " \
           "/ImageMatrix [3 0 0 2 0 0] /Decode [0 1] " \
           "/DataSource {currentfile 3 string readhexstring pop} >> image",
           "00ff00\n5e9999"],
        "a raw row procedure" =>
          ["4 2 8 [4 0 0 -2 0 2] {currentfile 4 string readstring pop} image",
           "\x00}\n%\xFF(> ".b],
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

      hex_rows.each do |row|
        it "keeps #{row} as hex image data through serialization" do
          program = ps.parse("#{hex_image}\n00ff00\n#{row}\n", engine: engine)
          reparsed = ps.parse(ps.serialize(program), engine: engine)
          [program, reparsed].each do |result|
            expect(result.body.grep(ps::Model::Program::InlineData).map(&:bytes))
              .to eq(["00ff00\n#{row}"])
          end
        end
      end

      it "resumes drawing after the last declared hex digit" do
        source = "#{hex_image}\n00ff00\n5e9999\n#{drawing}"
        body = ps.parse(source, engine: engine).body
        expect(body.grep(ps::Model::Program::InlineData).map(&:bytes))
          .to eq(["00ff00\n5e9999"])
        expect(body.grep(ps::Model::Operator).last(4).map(&:keyword))
          .to eq(%w[moveto lineto stroke showpage])
      end

      it "leaves short hex data and drawing commands as ordinary tokens" do
        source = "#{hex_image}\r\n00ff00\r\n#{drawing}"
        tokens = ps.tokenize(source, engine: engine)
        expect(tokens.find { |token| token.value == "00ff00" })
          .to have_attributes(type: :operator, position: [2, 1])
        program = ps.parse(source, engine: engine)
        output = ps.serialize(program)
        expect(output).to include("image%\n")
        reparsed = ps.parse(output, engine: engine)
        [program, reparsed].each do |result|
          expect(result.body.grep(ps::Model::Program::InlineData)).to be_empty
          expect(result.body.grep(ps::Model::Operator).last(4).map(&:keyword))
            .to eq(%w[moveto lineto stroke showpage])
        end
      end

      it "leaves a short hex payload at EOF as an ordinary token" do
        body = ps.parse("#{hex_image}\n00ff00", engine: engine).body
        expect(body.grep(ps::Model::Program::InlineData)).to be_empty
        expect(body.last.keyword).to eq("00ff00")
      end

      it "counts CR-only lines inside hex image data" do
        source = "#{hex_image}\r00ff00\r5E9999\rshowpage"
        expect(ps.tokenize(source, engine: engine).last)
          .to have_attributes(value: "showpage", position: [4, 1])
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
          .to raise_error(Eikogram::Ps::SyntaxError) { |error|
            expect(error.source_position).to eq([4, 5])
          }
      end

      it "keeps ASCII85 syntax out of grammar diagnostics" do
        source = "1 1 8 [1 0 0 -1 0 1] currentfile /ASCII85Decode filter " \
                 "image\n!!~>\nshowpage"
        grammar = Eikogram::Ps::Validation::Grammar
        expect(grammar.check(source, engine: engine)).to be_empty
      end

      it "rejects truncated binary and unterminated ASCII85 data" do
        prefix = "4 1 8 [4 0 0 -1 0 1] currentfile "
        tails = ["image\nabc", "/ASCII85Decode filter image\n!!!!!"]
        tails.each do |tail|
          expect { ps.parse(prefix + tail, engine: engine) }
            .to raise_error(Eikogram::Ps::LexError)
        end
      end

      it "leaves comments, strings and unexecuted procedures alone" do
        source = "% currentfile image\n(currentfile /ASCII85Decode filter) " \
                 "{ 1 1 8 [1 0 0 -1 0 1] currentfile image }\n} "
        expect { ps.parse(source, engine: engine) }
          .to raise_error(Eikogram::Ps::SyntaxError) { |error|
            expect(error.source_position).to eq([3, 1])
          }
      end

      it "does not treat an unrelated currentfile as an image source" do
        source = "currentfile pop 1 1 8 [1 0 0 -1 0 1] (x) image\n}"
        expect { ps.parse(source, engine: engine) }
          .to raise_error(Eikogram::Ps::SyntaxError)
      end
    end
  end
end
