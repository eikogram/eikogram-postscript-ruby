# frozen_string_literal: true

require "rake"
require "spec_helper"

load File.expand_path("../../../rakelib/capability.rake", __dir__)

RSpec.describe CapabilityCorpus do
  { "svg" => "ps2svg_corpus.json",
    "raster" => "raster_corpus.json" }.each do |target, filename|
    context "with the #{target} report" do
      let(:checked_in) do
        path = File.expand_path("../../../data/capability/#{filename}", __dir__)
        File.binread(path)
      end

      it "matches the checked-in #{target} report byte for byte" do
        expected = described_class.json(target).b
        expect(checked_in).to eq(expected), "Run rake capability:corpus"
      end

      it "counts dtransform as fully supported in img.ps" do
        image = JSON.parse(checked_in).fetch("files").find do |file|
          file.fetch("path") == "spec/fixtures/ps2svg/img.ps"
        end
        expect(image.fetch("totals").fetch("full")).to eq(150)
        expect(image.fetch("entries")).to include(
          a_hash_including("keyword" => "dtransform", "count" => 1,
                           "status" => "full"),
        )
      end
    end
  end
end
