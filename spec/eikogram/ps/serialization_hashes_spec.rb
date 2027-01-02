# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require_relative "../../../script/serialization_hashes"

RSpec.describe SerializationHashes do
  let(:manifest) { YAML.safe_load_file(described_class::MANIFEST) }

  it "matches the manifest and repeats the same bytes without timestamps" do
    hashes = described_class.generate do |path, format, program, bytes|
      repeated = Eikogram::Ps.serialize(program, eps: format == "eps",
                                                 canonical: true)
      aggregate_failures("#{path} (#{format})") do
        expect(repeated).to eq(bytes)
        expect(bytes).not_to include("%%CreationDate")
        expect(bytes).not_to match(/\b\d{4}-\d{2}-\d{2}|\d{2}:\d{2}:\d{2}\b/)
      end
    end
    expect(hashes).to eq(manifest)
  end

  it "matches the manifest in a child with a different locale and time zone" do
    script = File.join(__dir__, "../../../script/serialization_hashes.rb")
    output, error, status = Open3.capture3(
      { "LC_ALL" => "de_DE.UTF-8", "TZ" => "Pacific/Chatham" },
      RbConfig.ruby, script, binmode: true
    )
    expect(status).to be_success, error
    expect(YAML.safe_load(output)).to eq(manifest)
  end
end
