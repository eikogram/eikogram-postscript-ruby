# frozen_string_literal: true

require "rake"
require "spec_helper"

load File.expand_path("../../../rakelib/capability.rake", __dir__)

RSpec.describe CapabilityCorpus do
  { "svg" => "ps2svg_corpus.json",
    "raster" => "raster_corpus.json" }.each do |target, filename|
    it "matches the checked-in #{target} report byte for byte" do
      path = File.expand_path("../../../data/capability/#{filename}", __dir__)
      expected = described_class.json(target).b
      expect(File.binread(path)).to eq(expected),
                                    "Run rake capability:corpus"
    end
  end
end
