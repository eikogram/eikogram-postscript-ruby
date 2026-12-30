# frozen_string_literal: true

require "spec_helper"
require "eikogram/postscript/cli"
require "open3"
require "tempfile"

RSpec.describe Eikogram::Postscript::CLI do
  def serialize(path, locale)
    output, error, status = Open3.capture3(
      { "LC_ALL" => locale },
      RbConfig.ruby, "-Ilib", "exe/eikogram-postscript", "serialize", path,
      binmode: true
    )
    expect(status).to be_success, output + error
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
end
