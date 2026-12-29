# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"

RSpec.describe Eikogram::Postscript::Serializer do
  let(:creator) { "Canonical" }
  let(:expected) { File.binread(fixture_path("canonical/#{fixture}.ps")) }

  def serialize(program)
    described_class.call(program, creator: creator)
  end

  shared_examples "canonical bytes" do
    let(:program) { Eikogram::Postscript.parse(source) }

    it "matches the golden file on both calls and after reparsing" do
      output = serialize(program)
      expect(output.encoding).to eq(Encoding::BINARY)
      expect(output).to eq(expected)
      expect(serialize(program)).to eq(expected)
      expect(serialize(Eikogram::Postscript.parse(output))).to eq(expected)
    end
  end

  context "with byte strings at statement level and inside an array" do
    let(:fixture) { "strings" }
    let(:source) do
      "(\x007\x01\b\t\n\f\r\x1f ~\x7f\x80\xe9\xff) show\n" \
      "[(a(b)\\\\c) (é)] pop showpage\n".b
    end

    it_behaves_like "canonical bytes"
  end

  context "with nested dictionaries in source key order" do
    let(:fixture) { "dictionaries" }
    let(:source) do
      <<~PS
        %!PS-Adobe-3.0
        %%BoundingBox: 0 0 100.50 200
        %%EndComments
        << /Z 1.23456 /A << /y 0.50 /x -0.00001 >> /M [<< /b 2 /a 1 >>] >> pop
      PS
    end

    it_behaves_like "canonical bytes"

    it "matches the same bytes under a non-C locale" do
      script = <<~RUBY
        program = Eikogram::Postscript.parse($stdin.binmode.read)
        $stdout.binmode.write(Eikogram::Postscript.serialize(program, creator: ARGV.first))
      RUBY
      output, error, status = Open3.capture3(
        { "LC_ALL" => "de_DE.UTF-8" },
        RbConfig.ruby, "-Ilib", "-reikogram/postscript", "-e", script, creator,
        stdin_data: source, binmode: true
      )
      expect(status).to be_success, error
      expect(output).to eq(expected)
    end
  end

  [
    "/café % note\n%%Title: café\n",
    "%%Title: café\n/café\n",
    "%%DocumentFonts: café\n/café\n",
  ].each do |source|
    it "preserves name and DSC bytes for #{source.inspect}" do
      output = serialize(Eikogram::Postscript.parse(source))
      expect(output.encoding).to eq(Encoding::BINARY)
      expect(output).to include("/café\n".b, source.lines.grep(/^%%/).first.b)
      expect(output).to eq(serialize(Eikogram::Postscript.parse(source.b)))
      expect(serialize(Eikogram::Postscript.parse(output))).to eq(output)
    end
  end

  it "returns binary output even with a UTF-8 header" do
    output = described_class.call(Eikogram::Postscript.parse(""),
                                  creator: "Café")
    expect(output.encoding).to eq(Encoding::BINARY)
    expect(output).to include("%%Creator: Café\n".b)
  end
end
