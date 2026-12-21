# frozen_string_literal: true

require "eikogram/postscript"
require_relative "../../../support/ps_fuzz"

# rubocop:disable RSpec/SpecFilePathFormat
RSpec.describe Eikogram::Postscript, ".parse with DSC comments" do
  # rubocop:enable RSpec/SpecFilePathFormat
  include PsFuzz::ParserChecks

  it "reads structured fields in generated documents" do
    inputs = PsFuzz::ParserInputs.new(seed: PsFuzz::ParserInputs::SEED)
    programs = inputs.documents(count: PsFuzz::ParserInputs::COUNT)
    programs.each_with_index do |source, index|
      header = have_attributes(title: /Drawing \d+/, creator: "PsFuzz",
                               bounding_box: an_array_matching_box,
                               language_level: be_between(1, 3))
      expect_parse(source, index, have_attributes(header: header))
    end
  end

  def an_array_matching_box
    match([0, 0, a_value_between(1, 999), a_value_between(1, 999)])
  end

  ["%%\0\xff\xfe", "%%Title: \xff", "%!PS\n%%Title: \xff\n",
   "%%BoundingBox: \xff"].each_with_index do |source, index|
    it "handles invalid UTF-8 in DSC comments (case #{index})" do
      expect_parse(source, index, parse_outcome)
    end
  end

  it "handles incomplete DSC comments and sections" do
    [
      "%%", # Truncated comment marker at EOF.
      "%%Title:", # Missing title.
      "%%BoundingBox: 0 0 10", # Missing upper y coordinate.
      "%%Pages:", # Missing page count.
      "%%BeginResource: font Example\nshowpage\n", # Missing EndResource.
    ].each_with_index do |source, index|
      expect_parse(source, index, parse_outcome)
    end
  end
end
