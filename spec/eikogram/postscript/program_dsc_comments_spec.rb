# frozen_string_literal: true

require "eikogram/postscript"

RSpec.describe Eikogram::Postscript::Model::Program, "#dsc_comments" do # rubocop:disable RSpec/SpecFilePathFormat -- Keep the task's dedicated spec path.
  let(:source) do
    <<~PS
      %%DocumentNeededResources: font Helvetica
      %%+ font Times-Roman
      %%BeginResource: font EmbeddedFace
      /EmbeddedFace 1 def
      %%EndResource
    PS
  end

  it "preserves resource declarations, continuations and boundaries" do
    program = Eikogram::Postscript::Source.parse(source)
    comments = program.dsc_comments.map { |c| [c.text, c.body_index] }

    expect(comments).to eq([
                             ["%%DocumentNeededResources: font Helvetica", 0],
                             ["%%+ font Times-Roman", 0],
                             ["%%BeginResource: font EmbeddedFace", 0],
                             ["%%EndResource", 3],
                           ])
    # Body comments index their own marker node in the body.
    expect(program.body[3].text).to eq("EndResource")
    expect(program.body.size).to eq(4)
  end

  describe "#unknown_dsc_keywords" do
    let(:recognised) { described_class::RECOGNISED_DSC_KEYWORDS }

    let(:mixed_source) do
      <<~PS
        %%BoundingBox: 0 0 10 10
        %%Pages: 1
        %%DocumentNeededResources: font Helvetica
        %%+ font Times-Roman
        %%EndComments
        %%Page: 1 1
        {
        %%Page: inside 1
        }
        %%Trailer
        %% EOF
      PS
    end

    it "counts unknown keywords, not recognised ones or continuations" do
      program = Eikogram::Postscript::Source.parse(mixed_source)
      expect(program.unknown_dsc_keywords).to eq(
        "DocumentNeededResources" => 1, "Page" => 2, "Trailer" => 1,
      )
    end

    it "is empty when every keyword is recognised" do
      program = Eikogram::Postscript::Source.parse("%%Title: x\n%%EOF\n")
      expect(program.unknown_dsc_keywords).to eq({})
    end

    it "is a frozen list whose keywords the builder never leaves in custom" do
      lines = {
        "BoundingBox" => "0 0 10 10", "HiResBoundingBox" => "0 0 9.5 9.5",
        "Title" => "t", "Creator" => "c", "CreationDate" => "d",
        "Pages" => "1", "LanguageLevel" => "2",
        "EndComments" => nil, "EOF" => nil
      }
      source = lines.map do |key, value|
        value ? "%%#{key}: #{value}\n" : "%%#{key}\n"
      end.join
      program = Eikogram::Postscript::Source.parse(source)

      expect(recognised).to be_frozen
      expect(recognised).to match_array(lines.keys)
      expect(program.header.custom).to be_empty
      expect(program.unknown_dsc_keywords).to be_empty
    end
  end
end
