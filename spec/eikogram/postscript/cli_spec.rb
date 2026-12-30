# frozen_string_literal: true

require "spec_helper"
require "eikogram/postscript/cli"
require "open3"
require "rbconfig"
require "tempfile"
require "tmpdir"

RSpec.describe Eikogram::Postscript::CLI do
  let(:source) do
    <<~PS
      %!PS-Adobe-3.0
      %%Title: café
      %%Creator: José
      %%EndComments
      1 1 moveto
      showpage
      %%EOF
    PS
  end

  def serialize(path, locale)
    output, error, status = Open3.capture3(
      { "LC_ALL" => locale },
      RbConfig.ruby, "-Ilib", "exe/eikogram-postscript", "serialize", path,
      binmode: true
    )
    expect(status).to be_success, output + error
    output
  end

  def serialize_under(locale, path)
    output, error, status = Open3.capture3(
      { "LC_ALL" => locale },
      RbConfig.ruby, "-Ilib", "-reikogram/postscript",
      "-e", "Eikogram::Postscript::CLI.start(ARGV)", "serialize", path,
      binmode: true
    )
    expect(status).to be_success, "#{locale}: #{output}#{error}"
    output
  end

  it "serializes a UTF-8 DSC title to the same bytes in C and UTF-8 locales" do
    Tempfile.create(["title", ".ps"]) do |file|
      file.binmode
      file.write("%%Title: café\n")
      file.close

      expected = serialize(file.path, "en_US.UTF-8")
      expect(expected).to include("%%Title: café".b)
      expect(serialize(file.path, "C")).to eq(expected)
    end
  end

  it "serializes UTF-8 DSC comments to the same bytes across locales" do
    expected = Eikogram::Postscript.serialize(Eikogram::Postscript.parse(source))
    Dir.mktmpdir do |dir|
      path = File.join(dir, "input.ps")
      File.binwrite(path, source)
      %w[C en_US.UTF-8].each do |locale|
        expect(serialize_under(locale, path)).to eq(expected)
      end
    end
  end
end
